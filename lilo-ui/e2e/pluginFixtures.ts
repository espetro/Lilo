// Made-up plugins covering what the panel renders: each state of a row and each kind of declared setting.
import type { BridgePluginPanelRow, BridgePluginRow } from "../src/lib/bridge/protocol";

const dir = (id: string) => `/Users/example/Library/Application Support/Lilo/Plugins/${id}`;

export function pluginFixtures(): BridgePluginRow[] {
	return [
		// Enabled and running, everything it asked for granted.
		{
			id: "com.example.automations",
			title: "Automations",
			version: "1.2.0",
			enabled: true,
			running: true,
			bundled: true,
			approved: true,
			entry: "bin/automations.sh",
			entryKind: "script",
			capabilities: ["schedule", "tabs:read", "settings:store"],
			grantedCapabilities: ["schedule", "tabs:read", "settings:store"],
			settings: [
				{ name: "interval", type: "dropdown", title: "Check every", options: ["15m", "1h", "1d"], default: "1h" },
				{ name: "token", type: "password", title: "API token", required: true },
			],
			settingValues: { token: "example-token" },
			skills: ["lilo-automations"],
			skillConflicts: [],
			supportDir: dir("com.example.automations"),
			toolSchemaBytes: 620,
			firstFrameBytes: 410,
			lastUsedAt: 1_764_700_000,
		},
		// Enabled but idle: the sidecar wedged on its last call, was killed, and starts again on demand.
		{
			id: "com.example.connectors",
			title: "Connectors",
			version: "0.9.0",
			enabled: true,
			running: false,
			bundled: true,
			approved: true,
			entry: "bin/connectors.js",
			entryKind: "script",
			lastErrorKind: "deadlineExceeded",
			lastErrorDetail: "Error: connect ETIMEDOUT 192.0.2.10:443",
			capabilities: ["tabs:open"],
			grantedCapabilities: ["tabs:open"],
			settings: [],
			settingValues: {},
			skills: [],
			skillConflicts: [],
			supportDir: dir("com.example.connectors"),
			toolSchemaBytes: 380,
			firstFrameBytes: 0,
			lastUsedAt: 0,
		},
		// Disabled, nothing granted yet, one setting of each type.
		{
			id: "com.example.reading-list",
			title: "Reading List",
			version: "2.0.1",
			enabled: false,
			running: false,
			bundled: false,
			approved: false,
			entry: "bin/reading-list",
			entryKind: "binary",
			capabilities: ["page:read", "page:act", "files:plugin-dir"],
			grantedCapabilities: [],
			settings: [
				{ name: "folder", type: "text", title: "Folder name", default: "Reading" },
				{ name: "key", type: "password", title: "Sync key" },
				{ name: "order", type: "dropdown", title: "Order", options: ["Newest first", "Oldest first"] },
				{ name: "notify", type: "toggle", title: "Notify when saved", default: true },
				{ name: "limit", type: "number", title: "Keep at most", default: 50 },
				{ name: "account", type: "text", title: "Account", required: true },
			],
			settingValues: {},
			skills: [],
			skillConflicts: [],
			supportDir: dir("com.example.reading-list"),
			toolSchemaBytes: 240,
			firstFrameBytes: 0,
			lastUsedAt: 0,
		},
		// Failed validation: listed with its reason, never started.
		{
			id: "com.example.broken",
			title: "Broken Notes",
			version: "0.1.0",
			enabled: false,
			running: false,
			bundled: false,
			approved: false,
			entry: "bin/broken.sh",
			entryKind: "script",
			rejectionReason: "Unknown capability \"page:edit\" in capabilities.",
			capabilities: [],
			grantedCapabilities: [],
			settings: [],
			settingValues: {},
			skills: [],
			skillConflicts: [],
			supportDir: dir("com.example.broken"),
			toolSchemaBytes: 0,
			firstFrameBytes: 0,
			lastUsedAt: 0,
		},
	];
}


export function pluginPanelFixtures(): BridgePluginPanelRow[] {
	return [
		{
			id: "com.example.automations/tasks",
			pluginID: "com.example.automations",
			panelID: "tasks",
			title: "Tasks",
			view: {
				root: "root",
				elements: {
					root: {
						type: "column",
						props: {},
						children: ["inputRow", "summary", "row-task-one"],
					},
					inputRow: { type: "row", props: {}, children: ["taskInput", "addButton"] },
					taskInput: {
						type: "input",
						props: { name: "task", placeholder: "Add a task", value: { $bindState: "/inputs/task" } },
						on: { commit: { action: "panelAction", params: { action: "add" } } },
					},
					addButton: {
						type: "button",
						props: { title: "Add" },
						on: { press: { action: "panelAction", params: { action: "add" } } },
					},
					summary: { type: "text", props: { text: "2 tasks open" } },
					"row-task-one": { type: "row", props: {}, children: ["toggle-task-one", "title-task-one"] },
					"toggle-task-one": {
						type: "button",
						props: { title: "✓" },
						on: { press: { action: "panelAction", params: { action: "toggle:task-one" } } },
					},
					"title-task-one": { type: "text", props: { text: "Ship the notch" } },
				},
				state: { inputs: { task: "" } },
			},
			badge: "2",
			open: false,
			slot: "footer",
		},
	];
}
