---
name: lilo-memory
description: Read and write Lilo's shared agent memory. Use before user-specific work, and when the user states a durable preference or a task reaches an outcome worth remembering.
---

# Lilo shared memory

Requires Lilo with the Memory plugin enabled. When it is, `memory_search`, `memory_read`, and `memory_write` appear on the lilo-mcp tool surface for every MCP client and ACP conversation.

Use the memory deliberately:

1. Before user-specific work, call `memory_search` with the relevant project, preference or person words. Search reads only small L0 summaries.
2. Call `memory_read` only for a result that looks relevant; it returns the full Markdown memory.
3. When the user states a durable preference, fact or constraint, or a task reaches an outcome worth remembering, call `memory_write` with a short title, Markdown body and a few tags.
4. Update an existing memory by passing its `id` rather than writing a duplicate.
5. Never store passwords, tokens, private keys, one-time codes, or ephemeral task state. Session digests are already written by the plugin; use `memory_write` for distilled memory, not transcripts.

The store is readable Markdown in the plugin's support directory. If the tools are unavailable, say that Lilo's Memory plugin is not enabled instead of recreating memory somewhere else.
