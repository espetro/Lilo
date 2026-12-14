import assert from "node:assert/strict";
import test from "node:test";
import {
	capabilityLabelKey,
	coercePluginRow,
	installErrorKey,
	missingRequiredSettings,
	parseSettingInput,
	pluginStatus,
	settingValue,
	ungrantedCapabilities,
	type PluginRow,
} from "./pluginModel";

const row = (overrides: Partial<PluginRow> = {}): PluginRow =>
	coercePluginRow({ id: "com.example.checks", title: "Checks", version: "1.0.0", ...overrides })!;

test("a row with no id is dropped, and a missing title shows the id", () => {
	assert.equal(coercePluginRow({ title: "Nameless" }), null);
	assert.equal(row({ title: "" }).title, "com.example.checks");
});

test("cost metadata is coerced to nonnegative numbers", () => {
	const plugin = row({ toolSchemaBytes: 812, firstFrameBytes: 144, lastUsedAt: 1_764_700_000 });
	assert.equal(plugin.toolSchemaBytes, 812);
	assert.equal(plugin.firstFrameBytes, 144);
	assert.equal(plugin.lastUsedAt, 1_764_700_000);
	assert.equal(row({ toolSchemaBytes: -1 }).toolSchemaBytes, 0);
	assert.equal(row().lastUsedAt, 0);
});

test("skill metadata is coerced to safe string lists", () => {
	const plugin = row({ skills: ["lilo-checks", 3] as unknown as string[], skillConflicts: ["lilo-checks--checks", false] as unknown as string[] });
	assert.deepEqual(plugin.skills, ["lilo-checks"]);
	assert.deepEqual(plugin.skillConflicts, ["lilo-checks--checks"]);
	assert.deepEqual(row().skills, []);
});

test("install state and entry metadata are coerced with safe defaults", () => {
	const plugin = row({ bundled: true, approved: true, entry: "bin/checks.sh", entryKind: "script" });
	assert.equal(plugin.bundled, true);
	assert.equal(plugin.approved, true);
	assert.equal(plugin.entry, "bin/checks.sh");
	assert.equal(plugin.entryKind, "script");
	assert.equal(row().entryKind, "binary");
});

test("install failure codes map to catalog keys, unknown ones to the generic failure", () => {
	assert.equal(installErrorKey("invalidURL"), "plugins.errors.invalidURL");
	assert.equal(installErrorKey("alreadyInstalled"), "plugins.errors.alreadyInstalled");
	assert.equal(installErrorKey("checksumMismatch"), "plugins.errors.checksumMismatch");
	assert.equal(installErrorKey("invalidPlugin"), "plugins.errors.invalidPlugin");
	assert.equal(installErrorKey(undefined), "urlToast.installFailed");
});

test("a rejected manifest is never enabled, whatever the host says", () => {
	const rejected = row({ enabled: true, rejectionReason: "Unknown capability \"page:edit\"." });
	assert.equal(rejected.enabled, false);
	assert.equal(pluginStatus(rejected), "rejected");
});

test("sidecar failure state is coerced, unknown kinds dropped", () => {
	const failed = row({ lastErrorKind: "deadlineExceeded", lastErrorDetail: "fatal: wedged" });
	assert.equal(failed.lastErrorKind, "deadlineExceeded");
	assert.equal(failed.lastErrorDetail, "fatal: wedged");
	assert.equal(row({ lastErrorKind: "melted" as never }).lastErrorKind, undefined);
	assert.equal(row().lastErrorKind, undefined);
	assert.equal(row().lastErrorDetail, undefined);
});

test("status follows enabled and running", () => {
	assert.equal(pluginStatus(row()), "disabled");
	assert.equal(pluginStatus(row({ enabled: true })), "enabled");
	assert.equal(pluginStatus(row({ enabled: true, running: true })), "running");
});

test("only image data URLs are kept as an icon", () => {
	assert.equal(row({ icon: "data:image/png;base64,AAAA" }).icon, "data:image/png;base64,AAAA");
	assert.equal(row({ icon: "https://example.com/icon.png" }).icon, undefined);
	assert.equal(row({ icon: "javascript:alert(1)" }).icon, undefined);
});

test("settings of an unknown type or without a name are dropped", () => {
	const plugin = row({
		settings: [
			{ name: "interval", type: "dropdown", title: "Check every", options: ["15m", "1h"], default: "1h" },
			{ name: "color", type: "color" as never, title: "Color" },
			{ name: "", type: "text", title: "Nameless" },
		],
	});
	assert.deepEqual(plugin.settings.map((spec) => spec.name), ["interval"]);
});

test("a setting shows its value, else the manifest default, else the empty value of its type", () => {
	const plugin = row({
		settings: [
			{ name: "interval", type: "dropdown", title: "Check every", options: ["15m", "1h"], default: "1h" },
			{ name: "retries", type: "number", title: "Retries" },
			{ name: "notify", type: "toggle", title: "Notify" },
			{ name: "mode", type: "dropdown", title: "Mode", options: ["fast", "slow"] },
			{ name: "token", type: "password", title: "Token" },
		],
		settingValues: { retries: 3 },
	});
	const value = (name: string) => settingValue(plugin, plugin.settings.find((spec) => spec.name === name)!);
	assert.equal(value("retries"), 3);
	assert.equal(value("interval"), "1h");
	assert.equal(value("notify"), false);
	assert.equal(value("mode"), "fast");
	assert.equal(value("token"), "");
});

test("a number field commits a number, and nothing for text that is not one", () => {
	const spec = { name: "retries", type: "number", title: "Retries" } as const;
	assert.equal(parseSettingInput(spec, " 4 "), 4);
	assert.equal(parseSettingInput(spec, "0"), 0);
	assert.equal(parseSettingInput(spec, ""), null);
	assert.equal(parseSettingInput(spec, "many"), null);
	assert.equal(parseSettingInput({ name: "token", type: "text", title: "Token" }, " keep "), " keep ");
});

test("a required setting left empty is listed, a filled one or a switch is not", () => {
	const plugin = row({
		settings: [
			{ name: "token", type: "password", title: "Token", required: true },
			{ name: "host", type: "text", title: "Host", required: true },
			{ name: "agree", type: "toggle", title: "Agree", required: true },
			{ name: "note", type: "text", title: "Note" },
		],
		settingValues: { host: "example.com" },
	});
	assert.deepEqual(missingRequiredSettings(plugin).map((spec) => spec.name), ["token"]);
});

test("capabilities asked for and not granted are what enabling shows", () => {
	const plugin = row({ capabilities: ["tabs:read", "schedule", "page:act"], grantedCapabilities: ["schedule"] });
	assert.deepEqual(ungrantedCapabilities(plugin), ["tabs:read", "page:act"]);
	assert.deepEqual(ungrantedCapabilities(row({ capabilities: ["schedule"], grantedCapabilities: ["schedule"] })), []);
});

test("known capabilities have a catalog key, unknown ones show as written", () => {
	assert.equal(capabilityLabelKey("tabs:read"), "plugins.capabilities.tabsRead");
	assert.equal(capabilityLabelKey("storage:kv"), "plugins.capabilities.storageKV");
	assert.equal(capabilityLabelKey("tabs:delete"), undefined);
});
