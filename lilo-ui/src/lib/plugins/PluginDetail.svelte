<script lang="ts">
  import "../../lib/i18n/pluginCatalog";
  import UiBadge from "../../components/ui/UiBadge.svelte";
  import UiButton from "../../components/ui/UiButton.svelte";
  import UiInsetList from "../../components/ui/UiInsetList.svelte";
  import UiListRow from "../../components/ui/UiListRow.svelte";
  import UiToggle from "../../components/ui/UiToggle.svelte";
  import { formatByteSize, formatTimestamp } from "../format";
  import { getFormatLocale, getLocale, t } from "../i18n/state.svelte";
  import {
    reloadPlugin,
    setPluginCapability,
    setPluginSetting,
    showPluginInFinder,
    stopPlugin,
  } from "../../stores/plugins.svelte";
  import { capabilityLabelKey, missingRequiredSettings, pluginInitial, settingValue, type PluginRow } from "./pluginModel";
  import PluginSettingField from "./PluginSettingField.svelte";
  import PluginSwitch from "./PluginSwitch.svelte";

  interface Props {
    plugin: PluginRow;
    onenable: (enabled: boolean) => boolean;
  }

  let { plugin, onenable }: Props = $props();

  const rejected = $derived(Boolean(plugin.rejectionReason));
  const missing = $derived(new Set(missingRequiredSettings(plugin).map((spec) => spec.name)));
  const capabilityLabel = (capability: string): string => {
    const key = capabilityLabelKey(capability);
    return key ? t(key) : capability;
  };
</script>

<div class="plugin-detail">
  <UiInsetList>
    <UiListRow title={plugin.title} description={plugin.version && `v${plugin.version}`}>
      {#snippet icon()}
        <span class="detail-icon">
          {#if plugin.icon}<img class="detail-icon-image" src={plugin.icon} alt="" draggable="false" />{:else}{pluginInitial(plugin)}{/if}
        </span>
      {/snippet}
      {#snippet action()}
        {#if plugin.running}<UiBadge tone="success">{t("plugins.running")}</UiBadge>{/if}
        {#if plugin.skillConflicts.length}<UiBadge tone="danger">{t("plugins.skillConflict")}</UiBadge>{/if}
        {#if !plugin.bundled}<UiBadge tone="accent">{t("plugins.developer")}</UiBadge>{/if}
        <PluginSwitch {plugin} {onenable} />
      {/snippet}
    </UiListRow>
    {#if rejected}
      <div class="rejection" role="alert">
        <span class="rejection-title">{t("plugins.rejectedTitle")}</span>
        <span class="rejection-reason">{plugin.rejectionReason}</span>
      </div>
    {/if}
    {#if plugin.lastErrorKind}
      <div class="rejection" role="alert">
        <span class="rejection-title">{t("plugins.lastError")}: {t(`plugins.errorKind.${plugin.lastErrorKind}`)}</span>
        {#if plugin.lastErrorDetail}<span class="rejection-reason">{plugin.lastErrorDetail}</span>{/if}
      </div>
    {/if}
  </UiInsetList>

  {#if !rejected}
    <UiInsetList title={t("plugins.permissions")}>
      {#each plugin.capabilities as capability (capability)}
        {@const granted = plugin.grantedCapabilities.includes(capability)}
        <UiListRow title={capabilityLabel(capability)} description={granted ? undefined : t("plugins.notGranted")}>
          {#snippet action()}
            <UiToggle
              checked={granted}
              ariaLabel={t(granted ? "plugins.revokeLabel" : "plugins.grantLabel", { capability: capabilityLabel(capability), name: plugin.title })}
              onchange={(checked) => setPluginCapability(plugin.id, capability, checked)}
            />
          {/snippet}
        </UiListRow>
      {:else}
        <UiListRow title={t("plugins.noPermissions")} />
      {/each}
    </UiInsetList>

    {#if plugin.settings.length}
      <UiInsetList title={t("plugins.settings")}>
        {#each plugin.settings as spec (spec.name)}
          <div data-setting-id={`plugin:${spec.name}`}>
            <UiListRow title={spec.title} description={missing.has(spec.name) ? t("plugins.required") : undefined}>
              {#snippet action()}
                <PluginSettingField
                  {spec}
                  value={settingValue(plugin, spec)}
                  oncommit={(value) => setPluginSetting(plugin.id, spec.name, value)}
                />
              {/snippet}
            </UiListRow>
          </div>
        {/each}
      </UiInsetList>
    {/if}
  {/if}

  <UiInsetList title={t("plugins.cost")}>
    <UiListRow title={t("plugins.toolSchema")} description={formatByteSize(plugin.toolSchemaBytes, getLocale())} />
    <UiListRow title={t("plugins.firstFrame")} description={formatByteSize(plugin.firstFrameBytes, getLocale())} />
    <UiListRow
      title={t("plugins.lastUsed")}
      description={plugin.lastUsedAt ? formatTimestamp(plugin.lastUsedAt, getFormatLocale()) : t("plugins.neverUsed")}
    />
    <UiListRow title={t("plugins.process")} description={plugin.running ? t("plugins.running") : t("plugins.notRunning")}>
      {#snippet action()}
        {#if plugin.running}<UiButton onclick={() => stopPlugin(plugin.id)}>{t("plugins.stop")}</UiButton>{/if}
      {/snippet}
    </UiListRow>
  </UiInsetList>

  <UiInsetList>
    <UiListRow title={t("nav.reload")} description={plugin.entry}>
      {#snippet action()}
        <UiButton onclick={() => reloadPlugin(plugin.id)}>{t("nav.reload")}</UiButton>
      {/snippet}
    </UiListRow>
    <UiListRow title={t("plugins.folder")} description={plugin.supportDir}>
      {#snippet action()}
        <UiButton onclick={() => showPluginInFinder(plugin.id)}>{t("downloadsPanel.showInFinder")}</UiButton>
      {/snippet}
    </UiListRow>
  </UiInsetList>
</div>

<style>
  .plugin-detail {
    display: grid;
    gap: 22px;
  }

  .detail-icon {
    position: relative;
    display: flex;
    align-items: center;
    justify-content: center;
    width: 32px;
    height: 32px;
    overflow: hidden;
    border-radius: var(--radius-sm);
    background: var(--accent);
    color: var(--accent-text);
    font-size: var(--font-size-lg);
    font-weight: var(--font-weight-bold);
  }

  .detail-icon-image {
    position: absolute;
    inset: 0;
    width: 100%;
    height: 100%;
    object-fit: contain;
  }

  .rejection {
    display: grid;
    gap: 2px;
    padding: 11px 14px;
    background: color-mix(in srgb, var(--danger) 8%, transparent);
  }

  .rejection-title {
    color: var(--text-primary);
    font-size: var(--font-size-md);
    font-weight: var(--font-weight-medium);
  }

  .rejection-reason {
    color: var(--danger-text);
    font-size: var(--font-size-sm);
    overflow-wrap: anywhere;
  }

  .visually-hidden {
    position: absolute;
    width: 1px;
    height: 1px;
    overflow: hidden;
    clip-path: inset(50%);
    white-space: nowrap;
  }
</style>
