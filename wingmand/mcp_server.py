"""MCP server (stdio) that lets an agent such as Hermes query Wingman's memory. Read-only, like Wingman itself.

It is a thin client: every tool calls the running Wingman service on 127.0.0.1, which does search and answering.
Run:  uv run --with mcp python wingmand/mcp_server.py      (WINGMAN_PORT picks the service port, default 8787)
"""
import json, os
import httpx
from mcp.server.mcpserver import MCPServer

BASE = f"http://127.0.0.1:{os.environ.get('WINGMAN_PORT', '8787')}"
mcp = MCPServer("wingman")


@mcp.tool()
def wingman_ask(question: str, deep: bool = False) -> str:
    """Ask Wingman a question about the user's meetings, chat, docs, tickets and email. Answers cite sources."""
    r = httpx.post(BASE + "/ask", json={"q": question, "depth": "deep" if deep else "brief"}, timeout=180)
    r.raise_for_status(); body = r.text
    if body.startswith("\x1d"): body = body.split("\x1d", 2)[2]        # strip the sources header
    answer, _, footer = body.partition("\x1e")
    srcs = (json.loads(footer).get("sources") if footer else None) or []
    lines = [f"- {s.get('title') or s.get('head') or ''} ({s.get('source', '')}, {s.get('date', '')})" for s in srcs[:8]]
    return answer.strip() + ("\n\nSources:\n" + "\n".join(lines) if lines else "")


@mcp.tool()
def wingman_today() -> str:
    """Today's meetings with their brief and recap status (JSON)."""
    return httpx.get(BASE + "/today", timeout=30).text


@mcp.tool()
def wingman_brief(event_id: str = "") -> str:
    """The prepared brief for a meeting (JSON). Empty event_id gives the next meeting's brief."""
    return httpx.get(BASE + "/brief" + (f"?event={event_id}" if event_id else ""), timeout=30).text


if __name__ == "__main__":
    mcp.run()
