<script lang="ts">
  import "../../lib/i18n/pluginCatalog";
  import UiButton from "../../components/ui/UiButton.svelte";
  import UiInsetList from "../../components/ui/UiInsetList.svelte";
  import UiModal from "../../components/ui/UiModal.svelte";
  import UiTextField from "../../components/ui/UiTextField.svelte";
  import { closeSettingsSubpage, openSettingsSubpage } from "../../stores/panels.svelte";
  import {
    arePluginsLoaded,
    clearPluginInstallError,
    getPlugin,
    getPluginInstallError,
    getPluginInstallSucceeded,
    getPlugins,
    installPluginFromURL,
    isPluginInstallingURL,
    loadUnpackedPlugin,
    setPluginEnabled,
  } from "../../stores/plugins.svelte";
  import { t } from "../i18n/state.svelte";
  import { capabilityLabelKey, installErrorKey, ungrantedCapabilities, type PluginRow } from "./pluginModel";
  import PluginDetail from "./PluginDetail.svelte";
  import PluginListRow from "./PluginListRow.svelte";

  let { subpage }: { subpage: string | null } = $props();

  const plugins = $derived(getPlugins());
  const detailId = $derived(subpage?.startsWith("plugin:") ? subpage.slice("plugin:".length) : null);
  const detail = $derived(detailId ? getPlugin(detailId) : undefined);
  // The plugin whose permissions the sheet asks the user to allow before it starts.
  let grantingId = $state<string | null>(null);
  const granting = $derived(grantingId ? getPlugin(grantingId) : undefined);
  const grantList = $derived(granting ? ungrantedCapabilities(granting) : []);
  let installOpen = $state(false);
  let installURL = $state("");
  let installChecksum = $state("");
  let installSuccessBaseline = 0;
  const installBusy = $derived(isPluginInstallingURL());
  const installError = $derived(getPluginInstallError());

  // Removed from its folder while its page is open: fall back to the list.
  $effect(() => {
    if (detailId && arePluginsLoaded() && !detail) closeSettingsSubpage();
  });

  // Permissions are shown once, when the plugin is enabled with some it has not been granted; revoking one and
  // enabling again asks again for exactly that one.
  // Returns false when the plugin waits on the sheet, so its switch goes back to what the host says.
  function toggle(plugin: PluginRow, enabled: boolean): boolean {
    if (enabled && (!plugin.approved || ungrantedCapabilities(plugin).length)) {
      grantingId = plugin.id;
      return false;
    }
    setPluginEnabled(plugin.id, enabled);
    return true;
  }

  function confirmGrant(): void {
    if (grantingId) setPluginEnabled(grantingId, true);
    grantingId = null;
  }

  const label = (capability: string): string => {
    const key = capabilityLabelKey(capability);
    return key ? t(key) : capability;
  };

  function openInstallURL(): void {
    installSuccessBaseline = getPluginInstallSucceeded();
    installErrorClear();
    installOpen = true;
  }

  function installErrorClear(): void {
    clearPluginInstallError();
  }

  function closeInstallURL(): void {
    if (!installBusy) installOpen = false;
  }

  function submitInstallURL(): void {
    if (installURL.trim()) installPluginFromURL(installURL, installChecksum);
  }

  $effect(() => {
    if (installOpen && getPluginInstallSucceeded() !== installSuccessBaseline) installOpen = false;
  });
</script>

{#if detail}
  <PluginDetail plugin={detail} onenable={(enabled) => toggle(detail, enabled)} />
{:else if arePluginsLoaded()}
  <UiInsetList title={t("plugins.installed")}>
    {#snippet accessory()}
      <span class="install-actions">
        <UiButton variant="ghost" onclick={loadUnpackedPlugin}>{t("plugins.loadUnpacked")}</UiButton>
        <UiButton variant="ghost" onclick={openInstallURL}>{t("plugins.installURL")}</UiButton>
      </span>
    {/snippet}
    {#each plugins as plugin (plugin.id)}
      <PluginListRow
        {plugin}
        onopen={() => openSettingsSubpage("plugins", `plugin:${plugin.id}`)}
        onenable={(enabled) => toggle(plugin, enabled)}
      />
    {:else}
      <p class="empty">{t("plugins.empty")}</p>
    {/each}
  </UiInsetList>
  {#if !installOpen && installError}
    <p class="list-error" role="alert">
      {t(installErrorKey(installError.code))}{#if installError.detail}<span> — {installError.detail}</span>{/if}
    </p>
  {/if}
{/if}

{#if granting}
  <UiModal zone="plugin-grants" title={t("plugins.grantTitle", { name: granting.title })} oncancel={() => (grantingId = null)} ondefault={confirmGrant}>
    <p class="grant-message">{t("plugins.grantMessage", { name: granting.title })}</p>
    <div class="grant-entry">
      <span>{t(granting.entryKind === "script" ? "plugins.entryKinds.script" : "plugins.entryKinds.binary")}</span>
      <code>{granting.entry}</code>
    </div>
    {#if grantList.length}
      <ul class="grant-list grant-permissions">
        {#each grantList as capability (capability)}
          <li>{label(capability)}</li>
        {/each}
      </ul>
    {:else}
      <p class="grant-none">{t("plugins.noPermissions")}</p>
    {/if}
    {#if !granting.approved && granting.settings.length}
      <div class="grant-settings">
        <h4>{t("plugins.grantSettings")}</h4>
        <ul class="grant-list">
          {#each granting.settings as spec (spec.name)}
            <li>{spec.title}{#if spec.type === "password"}&nbsp;<span class="secret">({t("plugins.secret")})</span>{/if}</li>
          {/each}
        </ul>
      </div>
    {/if}
    {#snippet actions()}
      <UiButton onclick={() => (grantingId = null)}>{t("common.cancel")}</UiButton>
      <UiButton variant="primary" onclick={confirmGrant}>{t("plugins.grantEnable")}</UiButton>
    {/snippet}
  </UiModal>
{/if}

{#if installOpen}
  <UiModal zone="plugin-install-url" title={t("plugins.installURL")} oncancel={closeInstallURL} ondefault={submitInstallURL}>
    <p class="install-message">{t("plugins.installURLMessage")}</p>
    <div class="install-fields">
      <UiTextField
        value={installURL}
        type="url"
        ariaLabel={t("plugins.installURL")}
        placeholder={t("plugins.installURLPlaceholder")}
        onchange={(value) => (installURL = value)}
      />
      <UiTextField
        value={installChecksum}
        ariaLabel={t("plugins.checksumLabel")}
        placeholder={t("plugins.checksumLabel")}
        onchange={(value) => (installChecksum = value)}
      />
    </div>
    {#if installError}
      <p class="install-error" role="alert">
        {t(installErrorKey(installError.code))}{#if installError.detail}<span class="install-detail"> — {installError.detail}</span>{/if}
      </p>
    {/if}
    {#snippet actions()}
      <UiButton disabled={installBusy} onclick={closeInstallURL}>{t("common.cancel")}</UiButton>
      <UiButton variant="primary" busy={installBusy} disabled={!installURL.trim()} onclick={submitInstallURL}>{t("urlToast.install")}</UiButton>
    {/snippet}
  </UiModal>
{/if}

<style>
  .empty {
    margin: 0;
    padding: 32px 16px;
    color: var(--text-muted);
    font-size: var(--font-size-md);
    text-align: center;
  }

  .grant-message {
    margin: 0 0 var(--space-8);
    color: var(--text-secondary);
  }

  .grant-list {
    margin: 0;
    padding-left: 20px;
    color: var(--text-primary);
  }

  .grant-entry {
    display: flex;
    gap: var(--space-8);
    margin: 0 0 var(--space-8);
    color: var(--text-secondary);
    font-size: var(--font-size-sm);
  }

  .grant-entry code {
    color: var(--text-primary);
    overflow-wrap: anywhere;
  }

  .grant-none {
    margin: 0 0 var(--space-8);
    color: var(--text-secondary);
    font-size: var(--font-size-sm);
  }

  .grant-settings h4 {
    margin: var(--space-8) 0 4px;
    color: var(--text-primary);
    font-size: var(--font-size-sm);
  }

  .secret {
    color: var(--text-muted);
  }

  .list-error {
    margin: var(--space-8) 4px 0;
    color: var(--danger-text);
    font-size: var(--font-size-sm);
    overflow-wrap: anywhere;
  }

  .install-actions {
    display: flex;
    gap: var(--space-8);
  }

  .install-message {
    margin: 0 0 var(--space-12);
    color: var(--text-secondary);
  }

  .install-fields {
    display: grid;
    gap: var(--space-8);
  }

  .install-error {
    margin: var(--space-8) 0 0;
    color: var(--danger-text);
    font-size: var(--font-size-sm);
    overflow-wrap: anywhere;
  }
</style>
