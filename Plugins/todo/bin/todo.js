// Tasks sidecar: one shared CRUD list, nothing more. The host owns persistence through
// storage:kv and the chrome owns rendering; this process owns the list and its badge.
// JXA because macOS ships osascript, and the plugin protocol's JSON needs a real parser.

ObjC.import("Foundation");
ObjC.import("stdlib");
ObjC.bindFunction("_exit", ["void", ["int"]]);

const stdin = $.NSFileHandle.fileHandleWithStandardInput;
const stdout = $.NSFileHandle.fileHandleWithStandardOutput;

let buffer = "";
let hostRequestID = 0;
const queued = [];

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

// A synchronous plugin -> host request. Notifications that arrive while it waits are
// queued and handled after the response, preserving the sidecar's message order.
function hostRequest(method, params) {
    hostRequestID += 1;
    const id = hostRequestID;
    write({ jsonrpc: "2.0", id, method, params: params || {} });
    for (;;) {
        const line = readLineBlocking();
        if (line === null) throw new Error("host closed the plugin pipe");
        const object = parse(line);
        if (!object) continue;
        if (object.id === id && object.method === undefined) {
            if (object.error) throw new Error(object.error.message || "host request failed");
            return object.result;
        }
        queued.push(object);
    }
}

function emptyState() {
    return { items: [] };
}

function normalizeState(value) {
    if (!value || typeof value !== "object" || !Array.isArray(value.items)) return emptyState();
    const items = value.items.filter(item => item && typeof item.id === "string" && typeof item.title === "string")
        .map(item => ({ id: item.id, title: item.title, done: item.done === true, createdAt: item.createdAt || "" }));
    return { items };
}

function loadState() {
    return normalizeState(hostRequest("kv.get", { key: "todos" }));
}

function saveState(state) {
    hostRequest("kv.set", { key: "todos", value: state });
}

function findItem(state, id) {
    return state.items.find(item => item.id === id);
}

function addItem(title) {
    title = String(title || "").trim();
    if (!title) throw new Error("a task needs a title");
    const state = loadState();
    const item = {
        id: "task-" + Date.now().toString(36) + "-" + Math.floor(Math.random() * 100000).toString(36),
        title,
        done: false,
        createdAt: new Date().toISOString()
    };
    state.items.push(item);
    saveState(state);
    return item;
}

function updateItem(id, patch) {
    const state = loadState();
    const item = findItem(state, id);
    if (!item) throw new Error("unknown task " + JSON.stringify(id));
    if (typeof patch.title === "string" && patch.title.trim()) item.title = patch.title.trim();
    if (typeof patch.done === "boolean") item.done = patch.done;
    saveState(state);
    return item;
}

function panelSpec(state) {
    const open = state.items.filter(item => !item.done);
    const children = ["inputRow", "summary"];
    const elements = {
        root: { type: "column", children },
        inputRow: { type: "row", children: ["taskInput", "addButton"] },
        taskInput: {
            type: "input",
            props: { name: "task", placeholder: "Add a task", value: { $bindState: "/inputs/task" } },
            on: { commit: { action: "panelAction", params: { action: "add" } } }
        },
        addButton: {
            type: "button",
            props: { title: "Add" },
            on: { press: { action: "panelAction", params: { action: "add" } } }
        },
        summary: {
            type: "text",
            props: { text: open.length ? open.length + (open.length === 1 ? " task open" : " tasks open") : "No open tasks." }
        }
    };
    for (const item of state.items.slice(-6)) {
        const rowKey = "row-" + item.id;
        const toggleKey = "toggle-" + item.id;
        const titleKey = "title-" + item.id;
        children.push(rowKey);
        elements[rowKey] = { type: "row", children: [toggleKey, titleKey] };
        elements[toggleKey] = {
            type: "button",
            props: { title: item.done ? "↺" : "✓" },
            on: { press: { action: "panelAction", params: { action: "toggle:" + item.id } } }
        };
        elements[titleKey] = { type: "text", props: { text: (item.done ? "Done: " : "") + item.title } };
    }
    if (state.items.length > 6) {
        children.push("moreText");
        elements.moreText = { type: "text", props: { text: "Showing the latest six tasks." } };
    }
    return { root: "root", elements, state: { inputs: { task: "" } } };
}

function syncPanel() {
    const state = loadState();
    const open = state.items.filter(item => !item.done).length;
    hostRequest("panel.update", {
        panel: "tasks",
        title: "Tasks",
        badge: open ? String(open) : null,
        view: panelSpec(state)
    });
}

function callTool(name, args) {
    let result;
    switch (name) {
        case "todo_list":
            result = loadState();
            break;
        case "todo_add":
            result = addItem(args.title);
            break;
        case "todo_update":
            result = updateItem(args.id, args);
            break;
        case "todo_complete":
            result = updateItem(args.id, { done: true });
            break;
        default:
            throw Object.assign(new Error("unknown tool " + JSON.stringify(name)), { code: -32601 });
    }
    syncPanel();
    return result;
}

function panelAction(params) {
    const action = typeof params.action === "string" ? params.action : "";
    const values = params.values && typeof params.values === "object" ? params.values : {};
    if (action === "add") {
        if (String(values.task || "").trim()) addItem(values.task);
    } else if (action.indexOf("toggle:") === 0) {
        const id = action.slice("toggle:".length);
        const state = loadState();
        const item = findItem(state, id);
        if (item) updateItem(id, { done: !item.done });
    }
    syncPanel();
}

const tools = [
    {
        name: "todo_list",
        description: "List the shared tasks, oldest first.",
        inputSchema: { type: "object" },
        consent: "read"
    },
    {
        name: "todo_add",
        description: "Add one task to the shared list.",
        inputSchema: {
            type: "object",
            properties: { title: { type: "string", description: "The task's title" } },
            required: ["title"]
        },
        consent: "reversible-write"
    },
    {
        name: "todo_update",
        description: "Rename a task or change whether it is done.",
        inputSchema: {
            type: "object",
            properties: {
                id: { type: "string" },
                title: { type: "string" },
                done: { type: "boolean" }
            },
            required: ["id"]
        },
        consent: "reversible-write"
    },
    {
        name: "todo_complete",
        description: "Mark one shared task as done.",
        inputSchema: {
            type: "object",
            properties: { id: { type: "string" } },
            required: ["id"]
        },
        consent: "reversible-write"
    }
];

function dispatch(object) {
    const params = object.params || {};
    switch (object.method) {
        case "initialize":
            return { result: { protocolVersion: 1, tools } };
        case "tools/call":
            try {
                return { result: callTool(params.name, params.arguments || {}) };
            } catch (error) {
                return { error: { code: error.code || -32603, message: String(error.message || error) } };
            }
        case "panel.opened":
        case "panel.closed":
            if (object.method === "panel.opened") {
                try { syncPanel(); } catch (_) { /* A revoked grant must not kill the sidecar. */ }
            }
            return null;
        case "panel.action":
            try { panelAction(params); } catch (_) { /* Notifications have nowhere to report to. */ }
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
    while (queued.length) process(queued.shift());
    const line = readLineBlocking();
    if (line === null) break;
    if (!line.trim()) continue;
    const object = parse(line);
    if (object) process(object);
}
$._exit(0);
