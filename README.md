<p align="center">
  <img src="docs/images/mervlan_manager.png" alt="MerVLAN Welcome" />
</p>

#

> [!IMPORTANT]
> To update an older or incompatible installation to v0.53.29 or above, use [standalone Emergency Repair followed by ordinary Update](docs/HELP.md#emergency-repair-followed-by-ordinary-update) on MAIN with `main` as the target. Older WebUI updaters may be incompatible with this release.

MerVLAN is an addon for Asuswrt‑Merlin that adds a **graphical VLAN manager directly inside the stock Asus/Merlin web UI**.

It is designed for AP‑mode deployments and lets you:

- Assign VLANs per SSID (Wi‑Fi network)
- Assign VLANs per physical LAN port
- (Experimental) Configure trunk ports for nodes connected directly to the main unit
- Synchronize VLAN config to other Asuswrt‑Merlin nodes over SSH

The addon installs under the normal Merlin web interface (LAN section) and handles the low‑level bridge/VLAN wiring for you.

> [!WARNING]
> **MerVLAN is not a router or managed switch.** It tags and bridges traffic at the AP; you still need a VLAN-aware upstream switch/firewall for routing, DHCP, and policy.

> [!TIP]
> New here or looking for setup details? Read the full [MerVLAN Help Guide](docs/HELP.md) for topology examples, requirements, supported devices, troubleshooting, and mapper instructions.  
> The full help guide is also available offline from within the MerVLAN UI. Click **INFO** → **Help**.

---

<a id="index"></a>

## Index

1. [Status / Beta Notes](#status-beta-notes)
2. [What MerVLAN Actually Does](#what-mervlan-actually-does)
3. [Key Features](#key-features)
4. [Requirements](#requirements)
5. [Limitations](#limitations)
6. [Install](#install)
7. [Uninstall](#uninstall)
8. [Update and Restore](#update)
9. [Logs & Debugging](#logs-debugging)
10. [Development / Testing Notes](#development-testing-notes)
11. [Changelog](#changelog)
12. [Help wanted: LAN/ETH port mapping (device support)](#help-wanted)
13. [Branches, Releases and Contributions](#branches-releases-and-contributions)
14. [Community Contributors](#community-contributors)
15. [License](#license)

---

<h2 id="status-beta-notes">Status / Beta Notes <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

- **[View the complete list of supported devices](docs/HELP.md#10-device-support)**
- **Status:** Public beta – expect bugs and breaking changes.
- **Mode:** **AP‑mode only** (main and nodes must be running as APs, not routers).
- For setup questions and general discussion, use [Discord](https://discord.com/invite/8c3C8q54hn) or [snbforums.com](https://www.snbforums.com/threads/mervlan-v0-52-1-dev-0-52-7-simple-and-powerful-vlan-management-beta.95936/).
- For reproducible bugs or broken features, open a [GitHub Issue](https://github.com/r80xcore/mervlan/issues) and include the complete retained **VLAN Manager** log from <kbd>INFO</kbd> → <kbd>View Logs</kbd>.

---

<h2 id="what-mervlan-actually-does">What MerVLAN Actually Does <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

MerVLAN configures Linux bridges and 802.1Q interfaces on supported Asuswrt-Merlin APs. Use the web UI to move selected SSIDs and LAN ports from the default LAN into VLANs.

### How It Works

* **Kernel-Level Bridge Isolation**  
  When you assign a VLAN ID to a Guest SSID or physical LAN port, MerVLAN creates a dedicated Linux bridge for that VLAN (e.g. `br20`), moves the corresponding wireless virtual interfaces (`wl0.1`, `wl1.1`) and Ethernet ports out of `br0`, and binds them to the new bridge. MerVLAN uses `ebtables`, DHCP Hold, and MAC Shield to reduce fallback to the default LAN during interface changes. A MAC Shield override exempts the selected MAC address from Shield blocking. The upstream network still controls inter-VLAN access.

* **802.1Q Uplink Trunking & WAN Native**  
  MerVLAN attaches each VLAN bridge to an 802.1Q tagged sub-interface on the uplink port (such as `eth0.20`), seamlessly trunking client traffic over your Ethernet backhaul to your upstream managed switch or router/firewall (like OPNsense, pfSense, UniFi, or MikroTik). You can also wrap the AP's own `br0` management interface onto a tagged **WAN Native VLAN** to isolate router administration onto its own network.
  A WAN Native VID is reserved on that device: do not reuse it for a managed SSID, LAN access port, or trunk. AiMesh nodes follow MAIN's effective native mode and each need their own DHCP reservation when it is tagged; standalone APs retain an independent mode.

* **Multi-Node Sync & Event-Driven Auto-Healing**  
  MAIN coordinates device-specific settings over authenticated SSH. With **Automatically sync settings to nodes** enabled, MAIN tracks settings-only synchronization after eligible saves, even if the browser closes. Use **Sync Nodes** to provision NODE runtime files. With **Apply on Boot** enabled, MerVLAN reapplies VLANs after reboot and runs event-driven and periodic health checks.

> [!NOTE]
> MerVLAN operates strictly at **Layer 2 (bridging and tagging)** on the access point. IP routing, DHCP server assignments, and inter-VLAN firewall rules remain entirely the responsibility of your upstream gateway.

---

<h2 id="key-features">Key Features <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

- **[SSID Configuration](docs/HELP.md#2-ssid-configuration)** – Map wireless guest networks to dedicated VLAN IDs with optional AP isolation.
- **[LAN Port Configuration](docs/HELP.md#3-lan-port-configuration)** – Assign individual physical ports to VLANs or configure trunk ports for connected devices.
- **[WAN Native VLAN](docs/HELP.md#4-wan-native-vlan)** – Encapsulate router and node management (`br0`) onto a tagged uplink VLAN.
- **[Apply Modes & Multi-Node](docs/HELP.md#5-applying-your-configuration)** – Apply to local router only, nodes only, or synchronized router + nodes over SSH.
- **[SSH Key Management](docs/HELP.md#6-ssh-key-install)** – Automated ED25519 key generation and guided setup for AiMesh and standalone APs.
- **[Active Clients & MAC Shield](docs/HELP.md#7-logs--monitoring)** – Refreshed VLAN client inventory, MAC Shield controls, and runtime logs.
- **[Settings & Dry Run](docs/HELP.md#settings-modal)** – Safe configuration simulation with Dry Run mode, STP, Pause Event Reactions, and Native SSID (ENS) controls.
- **[Boot Persistence & Auto-Heal](docs/HELP.md#5-applying-your-configuration)** – Automatic configuration re-apply on boot, event-driven healing, and a configurable periodic Heal interval that defaults to five minutes.
- **[Update, Backup & Restore](docs/HELP.md#8-updating-or-restoring-mervlan)** – One-click updates across release channels, automatic pre-update backups, user-state restore, and undo tools.

---

<h2 id="requirements">Requirements <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

- **Asuswrt‑Merlin firmware** with addon support on every device that will tag VLANs.
- **AP‑mode only** on all participating routers/APs.
- **JFFS enabled** for persistent storage.
- **SSH enabled** on the main AP and nodes. AiMesh nodes receive authorized keys through the firmware after reboot.
- **Ethernet backhaul** between the main unit, upstream switch, and nodes. Wi-Fi backhaul cannot preserve the required VLAN tags.
- **VLAN-aware upstream network** for routing, DHCP, and firewall policy.

Multi‑AP notes:

- Each node must either connect to a VLAN-aware switch or directly to a trunk-enabled LAN port on the main unit using the experimental MAIN → NODE topology.
- LAN-port VLAN assignments can be configured separately for the main AP and each node.
- AiMesh and standalone APs use different SSH-key setup steps. See [SSH Key Install](docs/HELP.md#6-ssh-key-install).

See [Getting Started](docs/HELP.md#1-getting-started-with-mervlan) for supported topology details.

---

<h2 id="limitations">Limitations <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

- Wireless VLAN assignments are limited by the usable SSID slots supported by each device. Wired-only VLANs can also be assigned to available LAN ports.
- Mesh behavior is constrained by Asus firmware:
  - Some models support more guest SSIDs than they can actually mesh; non‑mesh SSIDs will only broadcast from the main node.
  - Devices on VLANs use standard band steering; per‑VLAN steering is not supported.
- Experimental MAIN → NODE trunking supports one direct hop. NODE → NODE trunking is not supported.

---

<h2 id="install">Install <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

Only install if you are comfortable with **beta software** and have a way to recover (including factory reset) if something goes wrong.

Before installing, skim the [MerVLAN Help Guide](docs/HELP.md), especially the topology and requirements sections.

SSH into the AP and run this command. The addon will be placed under **LAN → MerVLAN** in the GUI:

```sh
(
BRANCH=main
BASE=/jffs/addons/mervlan

mkdir -p "$BASE" &&
/usr/sbin/curl -fsL --retry 3 --connect-timeout 15 \
    "https://raw.githubusercontent.com/r80xcore/mervlan/refs/heads/$BRANCH/install.sh" \
    -o "$BASE/install.sh" &&
chmod 0755 "$BASE/install.sh" &&
/bin/sh "$BASE/install.sh" full
)
```

<details>
<summary>Switch to <code>dev</code> branch</summary>

```sh
(
BRANCH=dev
BASE=/jffs/addons/mervlan

mkdir -p "$BASE" &&
/usr/sbin/curl -fsL --retry 3 --connect-timeout 15 \
    "https://raw.githubusercontent.com/r80xcore/mervlan/refs/heads/$BRANCH/install.sh" \
    -o "$BASE/install.sh" &&
chmod 0755 "$BASE/install.sh" &&
/bin/sh "$BASE/install.sh" full
)
```

</details>

Need an offline or locally staged installation archive instead? Follow the
[local-tarball installation flow](docs/HELP.md#install-from-a-local-tarball).
For an already-installed addon, use the separate
[local-tarball update flow](docs/HELP.md#update-from-a-local-tarball), not the
installer.

The guided installer lets you:

- Choose a package source. Leave **Latest stable release** selected (the default) for this release, or select **Development branch** to test `dev`. The command's `BRANCH` selects where to download the installer script, and the wizard independently selects the package to install.
- Review the SSH username and port used for nodes.
- Preserve an existing MerVLAN configuration or perform a clean installation.

For directed pre-release testing, change `BRANCH=main` in the installation command to the requested branch name. Select **Custom branch (advanced)** in the installer and enter the same branch name when prompted. Custom branches must contain a compatible MerVLAN installer and support files.

For installer test mode and other manual installation options, see [Install, Reinstall, and Uninstall Commands](docs/HELP.md#install-reinstall-and-uninstall-commands).

### Development install

Development builds may include fixes and features ahead of the stable channel. They can change between releases.

Development and test branches also contain the `dev-tools/` workspace. It
holds local tests, router-capable test drivers, safety helpers, evidence, and
development notes. Development `Sync Nodes` copies only the executable
router-capable tools to configured nodes; the production `main` branch does
not include this workspace.

If the web UI looks out of sync after manual file changes, use the log-preserving refresh described under [Install, Reinstall, and Uninstall Commands](docs/HELP.md#install-reinstall-and-uninstall-commands). Do not use a normal uninstall and install as a UI refresh because it can change service state.

---

<h2 id="uninstall">Uninstall <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

Standard uninstall removes the web UI and service hooks while preserving MerVLAN files and stored data. For Full Uninstall, SSH into MAIN and run `cd /` before using one of the absolute-path commands below. The addon directory is removed during cleanup. Before removal begins, every configured NODE must be reachable over SSH and pass trust verification. If any NODE fails preflight, Full Uninstall stops before removing the addon.

| Command | What it does |
| --- | --- |
| `sh /jffs/addons/mervlan/uninstall.sh full` | Confirm removal interactively by typing `UNINSTALL`, then answer a separate prompt about deleting retained backups. |
| `sh /jffs/addons/mervlan/uninstall.sh full --yes` | Fully uninstall MerVLAN non-interactively and keep retained backups. |
| `sh /jffs/addons/mervlan/uninstall.sh full --yes --delete-backups` | Fully uninstall MerVLAN non-interactively and permanently delete retained backups. |

After Full Uninstall completes successfully, reboot MAIN and all previously configured NODEs to complete removal. Existing VLAN configurations may remain active until reboot.

> [!CAUTION]
> Full Uninstall keeps retained backups by default in `/jffs/addons/mervlan_backups`. Choosing backup deletion removes that directory and its contents.

For standard uninstall and UI refresh commands, see [Install, Reinstall, and Uninstall Commands](docs/HELP.md#install-reinstall-and-uninstall-commands).

If Full Uninstall fails or a MerVLAN operation is stuck, follow [Emergency Full Cleanup](docs/HELP.md#emergency-full-cleanup) separately on MAIN and each affected NODE. The standalone cleaner asks for local cleanup confirmation, keeps completed backups by default, and prompts to reboot. Reboot each cleaned device before reinstalling.

---

<h2 id="update">Update and Restore <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

MerVLAN includes built-in update, backup, restore, and temporary undo tools. Open them by clicking the version button in the bottom-right corner of the web UI.

### Update

The **Update** tab can install a tagged release, the current `main` or `dev` version, or a custom test branch. It compares the selected version with your current installation, warns before a downgrade, and shows the changelog when one is available.

Choose **Stable (releases)** or **Stable (latest only)** for `main`, or **Development (dev)** to test `dev`. **OFF** runs ordinary Update and is the default Repair mode. **Adaptive** first replaces missing or mismatched files in the Repair manifest. **Full** replaces the entire manifest set. Integrated Repair + Update requires compatible installed components and uses the same validated source snapshot for both stages.

Update preserves settings, SSH keys, stored data, and manual backups. It keeps existing logs by default and creates an automatic backup before activation. MAIN is updated and verified first, then configured NODEs are synchronized. NODE failures are reported separately after MAIN succeeds.

For older or incompatible installations, use [standalone Emergency Repair followed by ordinary Update](docs/HELP.md#emergency-repair-followed-by-ordinary-update). Repair restores the files needed to run Update. These are two operations that resolve their source separately.

For an offline update, stage a complete `main` (or `dev`) archive and follow the [local-tarball update procedure](docs/HELP.md#update-from-a-local-tarball).

### Backup and Restore

MerVLAN keeps the three newest automatic update backups and up to three named manual backups. You can create, restore, or delete backups directly from the web UI.

Normal Restore keeps the current MerVLAN code and version and overlays validated user state from the selected backup. It merges archived settings into the current schema, restores archived MAC Shield and client-name databases where present, and restores the SSH identity and applicable durable NODE trust state. MerVLAN validates the archive and keeps the pre-restore installation available for rollback if activation fails.

**Undo Restore** and **Undo Update** return to the full installation from before the corresponding operation, including its code and version, while the temporary undo option is available. After integrated Repair + Update, Undo Update returns to the repaired pre-update installation. For interrupted or unresolved maintenance, use the recovery instructions for [Repair](docs/HELP.md#recover-an-interrupted-repair) or [Update and Restore](docs/HELP.md#emergency-recovery-for-an-interrupted-update-or-restore). The independent Update and Restore helper runs outside the active installation and can recover MAIN from a validated full backup.

For step-by-step instructions, see [Updating or Restoring MerVLAN](docs/HELP.md#8-updating-or-restoring-mervlan). For manual commands, see [Update, Backup, and Restore Commands](docs/HELP.md#update-backup-and-restore-commands). The same Help Guide is available from <kbd>INFO</kbd> &rarr; <kbd>Help</kbd> in the MerVLAN UI.

---

<h2 id="logs-debugging">Logs & Debugging <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

Open <kbd>INFO</kbd> for live command output, then select <kbd>View Logs</kbd> to access the VLAN Manager, CLI Output, Boot & Startup, and NODE worker logs.

On MAIN, open **Node worker logs** to select an individual worker log. Select a NODE and click <kbd>Pull Node Logs</kbd> to fetch its VLAN Manager and Boot & Startup logs over authenticated SSH after network changes settle. MAIN keeps a cached snapshot. Use <kbd>Download Log</kbd> to save the displayed log as text.

Runtime logs and cached NODE snapshots are stored in RAM and cleared on reboot. Save the **VLAN Manager** log before rebooting if you need it for a report. See [Logs & Monitoring](docs/HELP.md#7-logs--monitoring) for details.

---

<h2 id="development-testing-notes">Development / Testing Notes <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

MerVLAN is beta software developed primarily on ASUS AP-mode systems. Hardware and firmware behavior varies, so development builds and experimental trunk features need broader testing.

See [Branches, Releases and Contributions](#branches-releases-and-contributions) for development channels and [Get Help & Support](docs/HELP.md#11-get-help--support) for testing and discussion links. Developers working from `dev` should start with `dev-tools/README.md`.

---

<h2 id="changelog">Changelog <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

See the **[`changelog.txt`](changelog.txt)** in this repository for detailed version history and notes.

---

<h2 id="help-wanted">Help wanted: LAN/ETH port mapping (device support) <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

Accurate LAN-to-interface mappings are required to add official support for new routers. If your router runs Asuswrt-Merlin and is not yet in our supported device list, we would love your help mapping its ports! MerVLAN already supports 25+ models, and an interactive mapper script is available to guide you through the test, generate a report, and prepare a GitHub issue automatically.
See [Device Support and mapper instructions](docs/HELP.md#10-device-support) for the full supported-device table and step-by-step procedure.

### Models requiring testing
> [!TIP]
> This list is continuously updated, but unlisted older or newly released models running Asuswrt-Merlin are always welcome for testing!

**Wi-Fi 7 / BE series:**

- RT-BE58 Go
- RT-BE96U
- GT-BE98 Pro *(Note: base GT-BE98 is supported, but GT-BE98 Pro has a different port layout and is unverified)*
- GT-BE19000AI

**TUF Gaming series:**
- TUF-AX3000 v1 *(Note: TUF-AX3000_V2 is supported, but v1 remains unverified)*
- TUF-AX5400 v1

**Standard RT-AX series:**
- DSL-AX5400 *(Note: standard RT-AX5400 is supported, but DSL-AX5400 remains unverified)*

Models added to the support table are excluded from this list. Any help with testing is greatly appreciated.

---

<h2 id="branches-releases-and-contributions">Branches, Releases and Contributions <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

MerVLAN uses two primary branches:

- **`main`** is the recommended public beta and release branch.
  - **Stable (latest only)** updates install the current `main` branch version.
  - Tagged GitHub pre-releases are created from commits on `main`.
  - The Stable releases channel installs the selected tag archive rather than a GitHub release asset.

- **`dev`** is the active development and integration branch.
  - It may include newer fixes and features, but changes may be less tested, reworked, or removed before release.
  - It can be installed directly for testing but does not receive tagged releases.

Temporary test branches may also be created from `dev`, normally using names such as `dev-test1` or `dev-test2`. They are used for targeted development and testing and may change without notice.

Use **Custom branch (dev only)** when working with the maintainer on a specific change. See [Updating MerVLAN](docs/HELP.md#8-updating-or-restoring-mervlan) or the [CLI Usage](docs/HELP.md#9-cli-usage) reference for instructions.

### Contributing

Contributors should normally:

1. Create feature or fix branches from `dev`.
2. Submit pull requests back into `dev`.
3. Avoid targeting `main` directly unless requested by the maintainer.
4. Ensure that emergency fixes made against `main` are also merged or cherry-picked back into `dev`.
5. For complex or higher-risk work that needs isolated testing, request a temporary custom branch from the maintainer.

For how the addon works, start with `dev-tools/docs/README.md` on the `dev`
branch. If you are using an AI coding agent, tell it to read and start from
`dev-tools/RULES.md` (on `dev`). That is the portable entry point for project
rules, developer guidance, testing, and deployment constraints.

When a development version is ready for public beta, `dev` is merged into `main` and published as a tagged GitHub pre-release.

### Hardware Donations for Development

Expanding MerVLAN's device compatibility requires hands-on hardware to analyze kernel drivers and switch mappings. If you have upgraded away from ASUS and have retired routers that would otherwise gather dust in a closet or head for electronics recycling, donating them gives them a second life and directly supports ongoing development:

- **Especially useful:** Models with shared internal switch architectures (where multiple physical LAN ports are multiplexed behind a single kernel interface, such as the RT-AX88U or RT-BE92U), multi-gigabit units, or newer Wi-Fi 6/7 hardware.
- **Location & shipping:** As development is based in Sweden (EU), donations from within Europe are preferred to keep shipping practical and avoid prohibitive international freight costs and customs fees.
- **Get in touch:** If you have surplus gear you'd be happy to pass along to the test lab, feel free to connect via [Discord](https://discord.com/invite/8c3C8q54hn) or send a PM on [SNB Forums](https://www.snbforums.com/threads/mervlan-v0-52-1-dev-0-52-7-simple-and-powerful-vlan-management-beta.95936/).

---

<h2 id="community-contributors">Community Contributors ⭐ <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

Thanks to everyone who ran the hardware mapper and submitted a device profile. These reports directly expand MerVLAN's hardware support.

**Model collection from GitHub:**

bieniu, pxdl, davittoncat, RikshaDriver, Mudcrab353, franzatkiermeyereu, mdraco11, tooty-1135, getBoolean, piratak, kashif789us, bigadron, MathNerd28, peternovakovster, MrKlausz, jameshavel-0805, AtlasVector, Alacard


**Model collection from SNBForums:**

mistermoonlight1, kstamand, commodoro, amplatfus, jksmurf, brzd, ika

### Special thanks

Special thanks to **agnithin** and **inventor7777** for contributing code, ideas, and continued project support.

---

<h2 id="license">License <sub><sup><a href="#index">. . . [back to index]</a></sup></sub></h2>

See `LICENSE` for full license details.
