// Memory sidecar: a Markdown store agents can read directly, plus deterministic digests of
// committed conversation journals. No embeddings and no model black box: L0 sidecars carry
// the cheap retrieval text, the .md files carry the full memory. JXA because macOS ships
// osascript, and the plugin protocol's JSON needs a real parser.

ObjC.import("Foundation");
ObjC.import("stdlib");
ObjC.bindFunction("_exit", ["void", ["int"]]);

const fm = $.NSFileManager.defaultManager;
const stdin = $.NSFileHandle.fileHandleWithStandardInput;
const stdout = $.NSFileHandle.fileHandleWithStandardOutput;

let supportDir = "";
let buffer = "";

function write(object) {
    const line = $.NSString.alloc.initWithUTF8String(JSON.stringify(object) + "\n");
    stdout.writeData(line.dataUsingEncoding($.NSUTF8StringEncoding));
}

function fillBuffer() {
    const data = stdin.availableData;
    if (data === undefined || Number(data.length) === 0) return false;
    buffer += ObjC.unwrap($.NSString.alloc.initWithDataEncoding(data, $.NSUTF8StringEncoding));
    return true;
}

function readLineBlocking() {
    for (;;) {
        const index = buffer.indexOf("\n");
        if (index >= 0) {
            const line = buffer.slice(0, index);
            buffer = buffer.slice(index + 1);
            return line;
        }
        if (!fillBuffer()) return null;
    }
}

function parse(line) {
    try { return JSON.parse(line); } catch (_) { return null; }
}

function readText(path) {
    const text = $.NSString.stringWithContentsOfFileEncodingError(path, $.NSUTF8StringEncoding, $());
    return text === undefined || text.isNil() ? null : ObjC.unwrap(text);
}

function writeText(path, text) {
    const slash = path.lastIndexOf("/");
    if (slash > 0) fm.createDirectoryAtPathWithIntermediateDirectoriesAttributesError(path.slice(0, slash), true, $(), $());
    const string = $.NSString.alloc.initWithUTF8String(text);
    return string.writeToFileAtomicallyEncodingError(path, true, $.NSUTF8StringEncoding, $());
}

function memoriesDir() {
    return supportDir + "/memories";
}

function cleanId(id) {
    return String(id || "").toLowerCase().replace(/[^a-z0-9._-]/g, "-").replace(/^-+|-+$/g, "").slice(0, 120);
}

function newId() {
    return "mem-" + Date.now().toString(36) + "-" + Math.floor(Math.random() * 1000000).toString(36);
}

function isoNow() {
    return new Date().toISOString();
}

function oneLine(text, limit) {
    const compact = String(text || "").replace(/\s+/g, " ").trim();
    return compact.length > limit ? compact.slice(0, limit - 1).trim() + "…" : compact;
}

function fieldText(value) {
    return JSON.stringify(String(value || ""));
}

function memoryPath(id) {
    return memoriesDir() + "/" + id + ".md";
}

function l0Path(id) {
    return memoriesDir() + "/" + id + ".l0.md";
}

function keywords(text) {
    const seen = {};
    const words = String(text || "").toLowerCase().match(/[\p{L}\p{N}][\p{L}\p{N}'_-]{2,}/gu) || [];
    const out = [];
    for (const word of words) {
        if (seen[word] || /^https?$/.test(word)) continue;
        seen[word] = true;
        out.push(word);
        if (out.length >= 18) break;
    }
    return out;
}

function serializeFrontmatter(meta) {
    const keys = ["id", "title", "createdAt", "updatedAt", "source", "agentId", "conversationId", "sessionId", "tags"];
    const lines = ["---"];
    for (const key of keys) {
        if (meta[key] === undefined || meta[key] === null || meta[key] === "") continue;
        lines.push(key + ": " + JSON.stringify(meta[key]));
    }
    lines.push("---", "");
    return lines.join("\n");
}

function parseMemory(text, fallbackId) {
    const meta = { id: fallbackId, title: fallbackId, source: "user", tags: [] };
    let body = text;
    if (text.indexOf("---\n") === 0) {
        const end = text.indexOf("\n---", 4);
        if (end >= 0) {
            const front = text.slice(4, end).split("\n");
            body = text.slice(end + 4).replace(/^\s+/, "").replace(/\s+$/, "");
            for (const line of front) {
                const match = line.match(/^([A-Za-z]+): (.*)$/);
                if (!match) continue;
                try { meta[match[1]] = JSON.parse(match[2]); } catch (_) { meta[match[1]] = match[2]; }
            }
        }
    }
    meta.body = body;
    return meta;
}

function readMemory(id) {
    id = cleanId(id);
    if (!id) return null;
    const text = readText(memoryPath(id));
    return text === null ? null : parseMemory(text, id);
}

function writeMemory(meta) {
    meta.id = cleanId(meta.id) || newId();
    meta.title = oneLine(meta.title || meta.body || "Memory", 90) || "Memory";
    meta.body = String(meta.body || "").trim();
    if (!meta.body) throw new Error("memory_write needs text");
    meta.createdAt = meta.createdAt || isoNow();
    meta.updatedAt = isoNow();
    meta.source = meta.source || "user";
    if (!Array.isArray(meta.tags)) meta.tags = [];
    if (!writeText(memoryPath(meta.id), serializeFrontmatter(meta) + meta.body + "\n")) {
        throw new Error("could not write " + memoryPath(meta.id));
    }

    const summarySource = meta.title + "\n" + meta.body;
    const l0 = serializeFrontmatter({
        id: meta.id,
        title: meta.title,
        updatedAt: meta.updatedAt,
        source: meta.source,
        tags: meta.tags
    }) + "# " + meta.title + "\n\n"
        + "Keywords: " + keywords(summarySource).join(", ") + "\n\n"
        + oneLine(summarySource, 900) + "\n";
    if (!writeText(l0Path(meta.id), l0)) throw new Error("could not write " + l0Path(meta.id));
    return meta;
}

function memoryReply(meta) {
    return {
        id: meta.id,
        title: meta.title,
        createdAt: meta.createdAt,
        updatedAt: meta.updatedAt,
        source: meta.source,
        tags: meta.tags || [],
        path: memoryPath(meta.id),
        l0Path: l0Path(meta.id)
    };
}

function writeTool(args) {
    const existing = args.id ? readMemory(args.id) : null;
    const meta = existing || {};
    meta.id = args.id || meta.id;
    meta.title = args.title !== undefined ? args.title : meta.title;
    meta.body = args.text !== undefined ? args.text : meta.body;
    if (Array.isArray(args.tags)) meta.tags = args.tags.map(String).slice(0, 12);
    if (!existing || args.id === undefined) {
        meta.createdAt = isoNow();
        meta.source = typeof args.source === "string" && args.source ? args.source : "agent";
    }
    return memoryReply(writeMemory(meta));
}

function listL0Files() {
    const dir = memoriesDir();
    const list = fm.contentsOfDirectoryAtPathError(dir, $());
    if (list === undefined || list.isNil()) return [];
    const names = [];
    for (let index = 0; index < Number(list.count); index += 1) {
        const name = ObjC.unwrap(list.objectAtIndex(index));
        if (/\.l0\.md$/.test(name)) names.push(name);
    }
    return names.sort();
}

function parseL0(name, text) {
    const meta = parseMemory(text, name.replace(/\.l0\.md$/, ""));
    const lines = String(meta.body || "").split("\n");
    const keywordLine = lines.find(line => line.indexOf("Keywords: ") === 0);
    const summary = lines.filter(line => line && line.indexOf("# ") !== 0 && line.indexOf("Keywords: ") !== 0).join(" ");
    return {
        id: meta.id,
        title: meta.title,
        updatedAt: meta.updatedAt || "",
        source: meta.source || "user",
        tags: Array.isArray(meta.tags) ? meta.tags : [],
        keywords: keywordLine ? keywordLine.slice("Keywords: ".length) : "",
        text: summary
    };
}

function searchTool(args) {
    const query = String(args.query || "").toLowerCase().trim();
    const terms = query.match(/[\p{L}\p{N}][\p{L}\p{N}'_-]{0,}/gu) || [];
    const limit = Math.max(1, Math.min(20, Number(args.limit || 8)));
    const rows = [];
    for (const name of listL0Files()) {
        const text = readText(memoriesDir() + "/" + name);
        if (text === null) continue;
        const row = parseL0(name, text);
        const haystack = (row.title + "\n" + row.text + "\n" + row.keywords + "\n" + row.tags.join(" ")).toLowerCase();
        let score = 0;
        for (const term of terms) {
            let index = -1, count = 0;
            while ((index = haystack.indexOf(term, index + 1)) >= 0 && count < 8) count += 1;
            score += count * (row.title.toLowerCase().indexOf(term) >= 0 ? 3 : 1);
        }
        if (!terms.length || score > 0) rows.push({ row, score });
    }
    rows.sort((a, b) => (b.score - a.score) || String(b.row.updatedAt).localeCompare(String(a.row.updatedAt)));
    return {
        memories: rows.slice(0, limit).map(({ row, score }) => ({
            id: row.id,
            title: row.title,
            updatedAt: row.updatedAt,
            source: row.source,
            tags: row.tags,
            score,
            snippet: oneLine(row.text, 260),
            l0Path: l0Path(row.id)
        }))
    };
}

function readTool(args) {
    const meta = readMemory(args.id);
    if (!meta) throw new Error("unknown memory " + JSON.stringify(args.id));
    return Object.assign(memoryReply(meta), { text: meta.body });
}

function contentText(entry) {
    const content = entry && entry.content;
    return content && typeof content.text === "string" ? content.text : "";
}

function journalConversation(journal) {
    let parsed;
    try { parsed = JSON.parse(readText(journal) || "{}"); } catch (_) { return null; }
    if (!parsed || !Array.isArray(parsed.log)) return null;
    const user = [], agent = [];
    for (const entry of parsed.log) {
        if (!entry || typeof entry !== "object") continue;
        if (entry.sessionUpdate === "lilo_user" && typeof entry.text === "string") user.push(entry.text.trim());
        if (entry.sessionUpdate === "agent_message_chunk") {
            const text = contentText(entry).trim();
            if (text) agent.push(text);
        }
    }
    const join = parts => parts.filter(Boolean).join("\n\n").trim();
    return { user: join(user), agent: join(agent) };
}

function clip(text, limit) {
    text = String(text || "").trim();
    return text.length > limit ? text.slice(0, limit).trim() + "\n\n[clipped]" : text;
}

function ingestSession(params) {
    if (typeof params.journal !== "string" || !params.journal) return;
    const conversationId = cleanId(params.conversationId);
    if (!conversationId) return;
    const conversation = journalConversation(params.journal);
    if (!conversation || (!conversation.user && !conversation.agent)) return;
    const id = "session-" + conversationId;
    const existing = readMemory(id) || {};
    const firstUser = conversation.user.split(/\n\n/)[0] || conversation.agent || "Conversation";
    const entries = Number(params.entries || 0);
    const checkpoints = Number(params.checkpoints || 0);
    const body = "# Session digest\n\n"
        + "Ledger: " + entries + " journal entries, " + checkpoints + " checkpoints.\n\n"
        + "## User\n\n" + clip(conversation.user || "No user text was committed.", 12000) + "\n\n"
        + "## Agent\n\n" + clip(conversation.agent || "No agent answer was committed.", 12000) + "\n";
    writeMemory({
        id,
        title: oneLine(firstUser, 90) || "Conversation",
        body,
        createdAt: existing.createdAt,
        source: "session",
        agentId: typeof params.agentId === "string" ? params.agentId : undefined,
        conversationId: typeof params.conversationId === "string" ? params.conversationId : undefined,
        sessionId: typeof params.sessionId === "string" ? params.sessionId : undefined,
        tags: ["session", typeof params.agentId === "string" ? params.agentId : "agent"].filter(Boolean).slice(0, 12)
    });
}

const tools = [
    {
        name: "memory_search",
        description: "Search the shared Markdown memory store through its L0 summaries. Use before user-specific work; empty query lists recent memories.",
        inputSchema: {
            type: "object",
            properties: {
                query: { type: "string", description: "Words to look for" },
                limit: { type: "number", description: "Maximum results, 1-20" }
            }
        },
        consent: "read"
    },
    {
        name: "memory_read",
        description: "Read one full Markdown memory after memory_search finds it.",
        inputSchema: {
            type: "object",
            properties: { id: { type: "string", description: "Memory id from memory_search" } },
            required: ["id"]
        },
        consent: "read"
    },
    {
        name: "memory_write",
        description: "Write or update a durable Markdown memory. Use for stable user preferences, facts and outcomes worth remembering; never secrets or ephemeral state.",
        inputSchema: {
            type: "object",
            properties: {
                id: { type: "string", description: "Existing memory id to update; omit for a new memory" },
                title: { type: "string", description: "Short memory title" },
                text: { type: "string", description: "Markdown memory body" },
                tags: { type: "array", items: { type: "string" }, description: "A few retrieval tags" }
            },
            required: ["title", "text"]
        },
        consent: "reversible-write"
    }
];

function dispatch(object) {
    const params = object.params || {};
    switch (object.method) {
        case "initialize":
            if (typeof params.supportDir === "string") supportDir = params.supportDir;
            return { result: { protocolVersion: 1, tools } };
        case "tools/call":
            try {
                switch (params.name) {
                    case "memory_search": return { result: searchTool(params.arguments || {}) };
                    case "memory_read": return { result: readTool(params.arguments || {}) };
                    case "memory_write": return { result: writeTool(params.arguments || {}) };
                    default:
                        return { error: { code: -32601, message: "unknown tool " + JSON.stringify(params.name) } };
                }
            } catch (error) {
                return { error: { code: -32603, message: String(error.message || error) } };
            }
        case "session.commit":
            try { ingestSession(params); } catch (_) { /* A malformed journal must not kill the sidecar. */ }
            return null;
        case "session.start":
        case "session.end":
            return null;
        default:
            return { error: { code: -32601, message: "Method not found" } };
    }
}

function process(object) {
    const reply = dispatch(object);
    if (!reply || object.id === undefined || object.id === null) return;
    reply.jsonrpc = "2.0";
    reply.id = object.id;
    write(reply);
}

for (;;) {
    const line = readLineBlocking();
    if (line === null) break;
    if (!line.trim()) continue;
    const object = parse(line);
    if (object) process(object);
}
$._exit(0);
