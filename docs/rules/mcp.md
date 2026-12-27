---
paths:
  - "Sources/Mcp/**"
  - "Sources/McpTests/**"
  - "Sources/McpTestHost/**"
  - "Sources/Common/agents/**"
  - "Sources/AppBundle/agents/**"
  - "test-mcp.sh"
  - "measure-mcp.sh"
---

# The MCP server for agents

- We follow the revision 2026-07-28 of https://modelcontextprotocol.io/specification, and the handshake of 2025-11-25 and 2025-06-18 (read 2026-12-26). A new one: read what changed, add it to
  `Revision`, and raise the versions in `script/mcp-test-tools`. The official tools decide what conforms (`./test-mcp.sh`), not our reading.
- Nothing but messages goes to stdout. Only `Output` writes there: no `print` in `Mcp`.
- What an agent may do is decided in the app, in `AgentGate`, for whoever sends the request. A check in `marspace mcp` is a courtesy to the model.
- A tool, an argument or a text for agents is never written in `Mcp`: it's declared with the command (`agentUse`, `ArgRole`, its page).
- Titles and names are what others wrote. They are values of fields, never part of a sentence of ours, and never in the log. Nor are the arguments and the name that a client gives itself.
- What the user can do about an error is in its text: the model reads it and tells them.
- A schema has no `anyOf`, `oneOf` or `allOf` at its top, since Claude refuses the tool. A list is a field of an object, since the older revisions allow no array.
- **What it may cost** (`./measure-mcp.sh`, in instructions, with the version of macOS and the load beside it). Above a limit it fails, and the branch isn't merged:
  - while it waits: nothing in an interval in which `script/idle-control.swift` does nothing, and no connection to the app. So no timer, no watcher, and no Network.framework, which watches the
    network after its first connection for as long as the process lives. Enough of them have to be quiet for the control, one after the other, or the test fails too: with something in
    each of them it was green whatever `marspace mcp` did;
  - a series of calls: `marspace mcp` and the app together no more than the same commands from a script;
  - every other command of `marspace`: no more than before the branch, beyond what two series of the same client differ by (`spread` in `AgentCostTest`). It's one program: each symbol that `Mcp` or
    `Cli` imports from a library is looked up at every start of every command, about 15,000 instructions each (`dyld_info -imports`). Code of our own costs next to nothing. What a branch may cost all
    the same is the owner's decision. The one for the server (`acceptedForTheServer`, 2026-12-27) is 1.7 %, for `workspace --help` only: +1.7 % in release builds, +1.30 to +1.36 % in four runs of the
    script. It holds only against a `marspace` without `mcp`, so not for the next branch.
- An error keeps its reason on its way to the agent and to the log, and the switch over it has no `default`. Evidence: "the socket belongs to another user" and "the versions don't
  fit" both came out as "isn't running" (`AppLinkTest`). `marspace mcp` runs for days: think of the MarSpace that was updated meanwhile, and answers what this one doesn't know.
