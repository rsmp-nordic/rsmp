# Configuration

## Overview
RSMP uses option classes to handle configuration for sites and supervisors. These classes provide:

- File-based configuration via YAML
- JSON Schema validation with descriptive errors
- Safe access to nested values using Ruby's `dig`
- Deep merging of provided values with defaults

## Option classes

- `RSMP::Site::Options` for sites
- `RSMP::Supervisor::Options` for supervisors
- `RSMP::TLC::TrafficControllerSite::Options` for TLC sites

Each class applies defaults and validates the configuration against a JSON Schema located in `lib/rsmp/options/schemas/`.

Field types and unknown keys are checked before defaults are applied. The `required_settings.json`
and `required_supervisor_settings.json` schemas then check required settings after defaults and
supervisor site inheritance are resolved:

- Every configured signal plan must have a `cycle_time`.
- Omitting `components` gives a site one main component, `C1`. A generic site pinned to Core
  3.3.0 can supply its own nonempty inventory using any component groups. Older Core versions
  and the TLC simulator require a main component. Component IDs must be unique across groups.
  Sites that offer Core 3.3.0 check their inventory against the ComponentList schema during startup.
- A site in `server` role must have a `port`, either explicitly or from its first supervisor endpoint.
  With `supervisors: []`, the port must be explicit.

`inputs.programming: {}` is allowed and means no programmed input actions.

## Version strings

Core 3.3.0 and later use exact `MAJOR.MINOR.PATCH` version strings for both Core and SXL negotiation.

Earlier Core versions retain their historical wire formats for compatibility. In particular, the Core 3.2 release may be written as either `3.2` or `3.2.0`. The library resolves both to the `3.2.0` schema internally, but a supervisor responding to a legacy Version message uses the exact Core and SXL strings sent by the site. Ambiguous versions such as `3.1` are rejected because they do not identify one of the supported 3.1.x releases.

Configured SXL versions must use `MAJOR.MINOR.PATCH`, for example `sxls: { tlc: '1.2.0' }`.
Each SXL name maps to a version string or a non-empty, ordered list of distinct version strings.
The scalar setting `latest` resolves to the newest installed release for that SXL. Core 3.3 requests
offer the highest compatible version of each SXL regardless of the order of the list. A mixed Core
offer uses the same primary SXL if the peer negotiates a legacy Core version.
Abbreviated versions such as `1.2` and versions with suffixes are rejected in configuration and CLI overrides.
For connections using a Core version before 3.3.0, equipment may still send legacy SXL strings such as `1.2`.
The supervisor compares their three-part equivalents against the configured version and uses the original string in its response.

The supervisor rejects a legacy Version message when the offered SXL version
does not match its effective configuration for that site, even if a schema for the offered version is available.
For example, with `tlc: '1.2.1'` configured, an offer of `1.0.15` receives `MessageNotAck` and the
connection closes. Its `rea` field identifies the requested and supported versions.
Core 3.3.0 uses the SXL response statuses described below.

## SXL hints for testing

**SXL hints and reconnect-based switching are an optional testing convention, not part of the RSMP Core specification.**
Other equipment is not expected to understand them. Hints apply only to handshakes offering Core versions
before 3.3.0. Core 3.3.0 uses its standard SXL response statuses.

A site configured with a single version string always uses that version and ignores hints.
A list enables hint handling for that SXL name:

```yaml
core_version: '3.2.2'
sxls:
  tlc: ['1.2.1', '1.0.15', '1.2.0']
```

Configure a legacy Core version explicitly. An initial rejection does not identify the selected Core version,
so hints are ignored if the request offers Core 3.3.0 or later, including mixed-version offers.

The site initially offers the first version, `1.2.1` in this example. It follows a hint only when
`MessageNotAck.oMId` refers to its outstanding initial Version request, before a Version response has been accepted.
On rejection, it closes the connection and uses the normal `intervals.reconnect` delay before reconnecting in client role.
A site in server role waits for the supervisor to reconnect.

The hint is a case-sensitive `hint:` token in `MessageNotAck.rea`. It must start at a word boundary,
so `thint:` does not count. The value must be a complete version, without extra version parts or suffixes,
and end at whitespace, a semicolon or the end of the string. For example:

```text
SXL tlc version 1.2.1 requested, but only 1.0.15 supported; hint: 1.0.15
```

`hint: 1.0.15` refers to the connection's single legacy `SXL` version. The gem takes this SXL from
the first entry in its `sxls` configuration. The hinted version must use `MAJOR.MINOR.PATCH` and appear
in that entry's configured list. Named hints and rejections containing multiple `hint:` tokens are ignored.

The last allowed hinted version is retained across ordinary reconnects and later rejections.
Missing, malformed or unlisted hints leave it unchanged. Unknown message IDs, rejections of other messages,
and rejections after Version acceptance cannot change the selection. Creating a new site instance or
restarting the process restores the first configured version.

A client site retains hints per configured supervisor host and port. A listening site has no
supervisor identity in a legacy rejection. It keeps the configured version on anonymous reverse
connections. A listener that can identify its peers before negotiation may override
`Site#supervisor_peer_key(socket)` to return a stable, distinct string for each logical supervisor.
Connections with a key retain hints, subscriptions and queued messages across source-port changes.
Different keys can connect simultaneously from one address. When a hint changes the SXL version,
the site clears that peer’s subscriptions and buffered messages.

With the default listener, a source IP owns one reverse connection and its outage queue.
Use distinct source IPs for separate supervisors or supply logical peer keys. Use the optional
`peer_key:` or `port:` filter with `find_supervisor` and `wait_for_supervisor` for a specific peer.

After a Core 3.3 exchange, `SupervisorProxy#supervisor_id` exposes the informational
`supervisorId` reported on that session. Legacy Version requests can report multiple
site IDs. `SiteProxy#site_ids` preserves their order, and the legacy response echoes the list.
The supervisor uses the first reported ID for incoming connection lookup and configuration.
The connection has one shared component inventory and subscription state.

On a supervisor, a version list means that any listed version is supported. A legacy SXL mismatch is rejected
with a hint for the first version in that list (or the single configured version). A supported offer is accepted
even if it is not the first entry. All listed versions must have schemas available locally.
Core 3.3.0 continues to report `mismatch` with a sorted `supported` list; that response does not trigger automatic switching.

For matrix testing, use a separate run with one fixed supervisor version for each matrix entry.
Wait for a matching handshake before running tests, and serialize runs sharing a physical site.
A version retained from a previous run will then be rejected with the next run's required version.

## Core 3.3.0

Preliminary Core 3.3.0 support follows `rsmp_core` branch `3.3.0` at commit
`1aa02faf82da4f47fee57c43c546c092420aa576`, including PR #318. These rules apply only
when Core 3.3.0 is selected. Earlier Core versions retain their existing behavior.

SXL responses use `ok`, `unsupported`, `mismatch` and `expected`. Only `ok` enables
an SXL, at the exact offered version. `supported` is diagnostic and does not trigger
fallback. A connection can become ready even if no SXL is accepted.

Read `site.core_version` for the configured selection (including a historical spelling such as `3.2`), or `proxy.core_version` for the normalized version negotiated on that connection. A site with automatic selection and no configured value returns `nil` before and after connecting.

For Core 3.2.x, site `supervisors` entries accept `role: primary` or `role: secondary`. Only the primary receives alarms. All peers can use commands and status subscriptions independently. With no explicit primary, the first endpoint without a role becomes primary. Core 3.3 uses the negotiated `useAlarms` setting.

Set `sync_clock_from_watchdog: true` on a site to set its simulated clock from each legacy primary-supervisor watchdog, including the first at establishment. The default is disabled. Secondary supervisors and Core 3.3 connections leave the simulated clock alone. Connection deadlines use monotonic time.

Every accepted SXL must support the selected Core version according to its `minimum_core_version`.
With a pinned Core and no explicit SXL setting, the default is the newest compatible bundled TLC.
For legacy version lists, the site starts with the first compatible configured version. A supervisor
rejects an incompatible legacy offer and includes a hint only when it has a compatible alternative.

Set `use_alarms: false` in the supervisor's `default` or per-site configuration to
disable every Alarm message in both directions on a 3.3.0 connection. The default
is true.

The `timeouts.ready` setting gives each connection 30 seconds by default to
reach the ready state. For an incoming supervisor connection, the default site
settings bound the wait for the first Version frame. Once the site is identified,
its configured deadline is measured from the original accept time. A timeout
closes the session and emits a failure with code `handshake_timeout`.

Both nodes accept top-level `framing` settings. By default an incoming JSON payload may contain
up to 16 MiB, excluding the terminating form-feed byte. Set `framing.max_payload_bytes` to
accommodate larger component lists or status messages. The `framing.frame_timeout` deadline
starts with the first byte and defaults to 30 seconds. EOF between frames ends the stream
normally. An incomplete, oversized, or timed-out frame ends the connection before dispatch.

The default reconnect interval is 10 seconds, the periodic watchdog interval is 60 seconds,
and the acknowledgement timeout is 30 seconds. By default the gem reports an incoming watchdog
as missing after 120 seconds. Set shorter intervals and timeouts explicitly for accelerated tests.
Timing values are positive, finite seconds. The optional `intervals.after_connect` delay also accepts zero.

Set `intervals.reconnect: false` for one connection attempt, `intervals.watchdog: false` to
disable periodic watchdog sends, or `timeouts.watchdog: false` to disable incoming watchdog monitoring.
The initial Watchdog exchange is part of the handshake in every version. On a supervisor, place timing
settings under `default` or the individual site entry.

Before Version exchange, an identifiable invalid Version receives a MessageNotAck when its message
ID is valid. Other premature frames receive no acknowledgement on connections using Core 3.1.4
or later, or when the version is still unknown. A connection pinned to 3.1.2 or 3.1.3 retains the
earlier acknowledgement behavior.

The 3.3.0 handshake ends with ComponentList followed by a site-wide AggregatedStatus.
Readiness follows acknowledgement of that status; either MessageAck or MessageNotAck
completes this step. The initial status is mandatory even with `send_after_connect: false`.

AggregatedStatus has no `cId`, `fP` or `fS`. All false bits mean normal operation;
bits 2, 6 and 8 are always false in site messages. Bits 3, 4 and 5 indicate an active alarm
of priority 1, 2 and 3 respectively anywhere on the site, including SXLs rejected on the
connection. Legacy component fault flags apply only to component-level aggregates.
Read received bits through `SiteProxy#site_aggregated_status` and override
`Supervisor#site_aggregated_status_changed(site_proxy)` for notifications.
For 3.3.0, call `request_aggregated_status` or `request_aggregated_status_and_collect`
without a component. A supplied component argument is ignored on the wire. Legacy
requests remain component-addressed.

During replay, collectors receive historical messages in arrival order. The supervisor caches the
newest aggregate by its `aSTS` and the newest status by `sTs` for each component, code and attribute.
At equal status timestamps, a live value takes precedence over one marked `old`.

Use `add_component`, `remove_component` and `ComponentBase#update_metadata` to update
the inventory. Ready 3.3.0 connections receive a complete ComponentList after a change;
disconnected connections receive the current list in their next handshake. The
supervisor uses the received order for indexed data and logs a warning if IDs are outside natural
order. It retains unchanged component objects and rejects reports for IDs absent from the current list.
On older Core connections, status and alarm reports can introduce previously unknown components.
Component names are optional on the wire but must be nonempty strings when supplied.
The supervisor uses the component ID when a list entry omits its name, including
when a later list removes a previously supplied name.
Removing the last component is prohibited because the Core 3.3.0 schema requires a
nonempty ComponentList.

Subscription intervals use `uRt`, an integer or decimal
number represented as a string, e.g. `"2"` or `"0.5"`. Negative intervals are invalid.
Zero disables periodic updates and is valid only with `sOc: true`.
The Core source and vendored 3.3.0 schemas include this correction to the pinned baseline.

The Core alarm acknowledgement example omits `aTs` on the supervisor request.
The site supplies `aTs` on its acknowledgement report, when it records the event.
The bundled schemas accept requests with or without a valid timestamp and require
the timestamp on reports. Schema refresh applies this correction to source releases
that require a timestamp on both forms.

The isolated main-component requirement in `site_configuration.rst` is treated as
obsolete for 3.3.0 in favor of the component model and site-wide status definitions.

Validator follow-up should cover the new Version statuses and failures, both alarm
directions, site-wide status bits and fields, final-handshake ACK/NotAck, component
changes, and accepted-SXL filtering during initial synchronization and buffer replay.

## Loading a configuration file

Use the option classes to load a YAML configuration file:

- `RSMP::Site::Options.load_file(path)`
- `RSMP::Supervisor::Options.load_file(path)`

The top-level `log` section is separated into `log_settings`. Other keys are treated as settings for the site or supervisor.

## CLI usage

Use the CLI with a config file:

- `rsmp site --config path/to/site.yaml`
- `rsmp supervisor --options path/to/supervisor.yaml`

Both `--config` and `--options` are accepted as aliases.

## Example: site YAML

```yaml
site_id: RN+SI0001
connection_role: client
supervisors:
  - ip: 127.0.0.1
    port: 12111
sxls:
  tlc: "1.3.0"
components:
  main:
    TC:
message_buffer:
  max_messages: 10000
  statuses: true
log:
  json: true
```

`connection_role` controls which side opens the TCP connection:

- `client` means the node connects to configured remote endpoints.
- `server` means the node listens for incoming connections.

Configurable connection roles are available from Core 3.3.0.

For sites, `client` is the default and uses the `supervisors` endpoint list. A site in `server` role listens on `ip` and `port` instead.

```yaml
site_id: RN+SI0001
connection_role: server
ip: 0.0.0.0
port: 12111
core_version: "3.3.0"
sxls:
  tlc: "1.3.0"
```

## Message Buffer

Sites buffer outgoing alarm and aggregated status messages while a supervisor connection is down. Status updates are buffered according to `message_buffer.statuses`, which defaults to `true`.

```yaml
message_buffer:
  max_messages: 10000
  statuses: true
```

`statuses: true` buffers all subscribed status updates during communication disruption. To buffer only selected statuses, provide selectors:

```yaml
message_buffer:
  statuses:
    - sCI: S0001
      n: signalgroupstatus
```

Use `statuses: false` or an empty list to avoid buffering status updates. Subscriptions for statuses that are not buffered are removed when the connection is lost.

By default the site stores each supervisor’s queue in a separate SQLite database under
`$XDG_STATE_HOME/rsmp/buffers`, or `~/.local/state/rsmp/buffers` when the variable is unset.
Set `message_buffer.directory` in the site configuration or set `RSMP_BUFFER_DIRECTORY` for the
process. The configuration value takes precedence. Give parallel simulations of the same equipment
separate directories. Use `":memory:"` for a disposable queue in an isolated test.

A queue belongs to the site ID and supervisor endpoint. In server role a supplied logical peer key identifies
the queue across changes of source port. Anonymous reverse connections use the source IP. A site takes exclusive ownership of an existing
queue when it opens it and releases it on stop or process exit.

The site commits each buffered event before reporting it buffered. On reconnect it sends the
current state required by the negotiated Core version, then replays queued events in FIFO order.
It removes each eligible event after its socket write succeeds. An interrupted write leaves the
event available for replay with its original ID and timestamp. A crash between writing to the
socket and committing removal can cause the supervisor to receive the same event twice.
Restarting the site clears its subscriptions and preserves its on-disk queue.

## Example: supervisor YAML

```yaml
port: 12111
connection_role: server
default:
  sxls:
    tlc: "1.3.0"
  intervals:
    timer: 0.1
    watchdog: 0.1
log:
  json: true
sites:
  TLC001:
    sxls:
      tlc: "1.3.0"
    intervals:
      timer: 0.1
      watchdog: 0.1
    timeouts:
      connect: 1
      acknowledgement: 1
    components:
      main:
        TC:
```

Per-site configuration follows the supervisor-side site schema (`lib/rsmp/options/schemas/supervisor_site.json`). Each named site inherits the top-level `default` settings, including SXL versions and outbound endpoints. A site can replace the `sxls` map or the endpoint list. For unlisted site IDs, `sites.default` overrides the top-level defaults. The SXL name `core` is reserved for the RSMP core schema and cannot be used as an SXL key.

For supervisors, `server` is the default and listens on `ip`/`port`. A supervisor in `client` role connects out to the endpoints listed under each configured site. The outbound endpoint list uses the existing `supervisors` key in the per-site settings:

```yaml
connection_role: client
sites:
  RN+SI0001:
    core_version: "3.3.0"
    sxls:
      tlc: "1.3.0"
    supervisors:
      - ip: 127.0.0.1
        port: 12111
```

This reversed setup is used when the site listens and the supervision system initiates the connection.

## Supervisor settings

The following lists the top-level supervisor settings and the keys available for per-site configuration under `sites`.

Top-level supervisor settings

- `port`: integer|string - TCP port the supervisor listens on (default: `12111`).
- `ip` sets the listener address in server role and defaults to `0.0.0.0`.
- `connection_role`: string - `server` to listen for sites, or `client` to connect to configured site endpoints (default: `server`).
- `ips`: string or array - `'all'` or a list of allowed IP addresses.
- `site_id`: string - optional site identifier for the supervisor itself.
- `max_sites`: integer - limit concurrent connected sites.
- `default`: object - default settings applied to sites that don't have a specific `sites` entry. Contains keys:
  - `sxls`: object - default SXL versions for default sites, for example `{ "tlc": "1.3.0" }`.
  - `core_version`: string for the accepted RSMP Core version.
  - `intervals`: object with `timer`, `watchdog` (numbers, seconds).
  - `timeouts`: object with `watchdog`, `acknowledgement` (numbers, seconds).
- `log`: object - log settings (see `log_settings` elsewhere in docs).
- `sites`: mapping - per-site settings (see below).

## Per-site settings (`sites` mapping)

Each key under `sites` is a site id (for example `TLC001`) and the value is the supervisor-side configuration for that site. These settings tell the supervisor how to handle incoming connections from that specific site (which SXL/schema to use, per-site timeouts, component layout, etc.). Per-site configuration follows the supervisor-side schema at `lib/rsmp/options/schemas/supervisor_site.json`.

If a connecting site's id is not present under `sites`, the supervisor will fall back to the `default` settings. The runtime configuration check will raise `RSMP::ConfigurationError` if neither the site entry nor the default settings provide usable SXL information.


Common per-site keys

- `sxls` (object): SXL versions to use for this site, keyed by SXL name, for example `tlc: "1.3.0"`. The supervisor will attempt to load the corresponding schemas for these SXLs.
- `core_version` (string): accepted RSMP Core version for this site.
- `type` (string): optional human-readable type identifier.
- `site_id` (string): explicit site identifier (if different from the mapping key).
- `supervisors` (array): list of supervisor endpoints (objects with `ip` and `port`). Useful for reverse mappings or local-site configs.
- `components` (object): component definitions (same structure as site `components`), used by the supervisor-side proxies to set up component proxies.
- `intervals` (object): per-site timer settings - `timer`, `watchdog`, `reconnect`, `after_connect` (numbers, seconds).
- `timeouts` (object): per-site timeouts - `connect`, `watchdog`, `acknowledgement` (numbers, seconds).
- `send_after_connect` (boolean): whether to send messages after connect without waiting for additional events.
- `skip_validation` (array[string]): list of message types to skip JSON schema validation for this site.
- `security_codes` (object): map of security code levels to secrets.

## Site settings

The following lists the top-level site settings.

- `site_id` (string): site identifier sent in the Version message.
- `type` (string): optional site type.
- `connection_role` (string): `client` to connect to supervisors, or `server` to listen for supervisor connections (default: `client`).
- `ip` (string): bind address when `connection_role` is `server` (default: `0.0.0.0`).
- `port` (integer|string): listen port when `connection_role` is `server`. If omitted, it defaults to the first configured supervisor port.
- `supervisors` (array): supervisor endpoints used when `connection_role` is `client`.
- `sxls` (object): SXL versions used by the site, keyed by SXL name.
- `core_version` (string): RSMP Core version to use.
- `intervals` (object): timer settings - `timer`, `watchdog`, `reconnect`.
- `timeouts` (object): timeout settings - `watchdog`, `acknowledgement`.
- `send_after_connect` (boolean): whether to send messages after connect without waiting for additional events.
- `message_buffer` (object): outgoing message buffer settings.
- `components` (object): component definitions.
- `security_codes` (object): map of security code levels to secrets.

### TLC-specific settings

TLC-specific settings are used when a site uses the `tlc` SXL and include:

- `startup_sequence` (string): expected startup sequence for the traffic controller.
- `signal_plans` (object): signal plan definitions and timing information.
- `inputs` (object): input definitions for the controller.
- `live_output` (string|null): optional live output destination.

See `lib/rsmp/options/schemas/traffic_controller_site.json` for the full schema and examples.

## Validation

Invalid configurations raise `RSMP::ConfigurationError` with details about the failing path. The CLI prints these errors when loading config files.

Errors include the failing JSON pointer and helpful type hints, for example:

- `/supervisors: value at \`/supervisors\` is not an array (expected array, got string)`

## Defaults and overrides

Configuration values override defaults via deep merge. A notable exception is `components.main`, which replaces the default component list when provided.

## TLC dynamic bands

M0014 replaces extension values for the bands declared in each plan’s `dynamic_bands` mapping. S0023 reports the stored values. The simulator plays each signal group’s configured `states` string at one character per second. It models parameter exchange only for dynamic bands. Tests of physical phase redistribution require a controller that models the band boundaries.

The simulator has no designated fallback plan for a lost supervisor connection. S0034 reports the disabled timeout (zero minutes). M0023 accepts zero and returns unknown quality for requests to enable the timeout.

## TLC traffic measurements

Subscribe to S0201–S0208 with a positive interval and send-on-change disabled. The first update covers the first complete, aligned window after subscription. Each detector accepts a callable that supplies a measurement for the half-open UTC interval from `from` up to `to`.

```ruby
site.find_component('D1').traffic_measurements = lambda do |code, name, from:, to:|
  sample_counts.fetch([code, name, from, to], nil)
end
```

A missing measurement has unknown quality for an individual detector and contributes `-1` in an aggregate report. Aggregate values follow configured detector order.

### Simulated equipment restart

M0004 restarts the running TLC, closes its connections, clears alarms and runs the startup sequence. The CLI keeps the controller's security codes, input settings, plan parameters and schedules in memory across this restart. Timed commands keep their original expiry, and M0004 runs once after its response is written. Starting a new CLI process loads fresh settings from the configuration file.
