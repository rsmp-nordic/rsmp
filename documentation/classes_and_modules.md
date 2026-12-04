# Classes and Modules

## Overview

```text
Node (Logging, Task, EventSource)
├── Site (Components) ───────── owns SupervisorProxy connections
└── Supervisor ──────────────── owns SiteProxy connections

Proxy (Logging, Task, Distributor)
├── SupervisorProxy ─────────── represents a remote supervisor
└── SiteProxy (Components) ──── represents a remote site
```

A node runs its connections and timers under an Async parent task. Either endpoint can listen for TCP connections. The site and supervisor retain their RSMP roles in both transport directions.

A site owns its local components. Its SupervisorProxy handles status subscriptions, sends aggregated status and delegates incoming commands and status requests to those components.

A supervisor uses a SiteProxy to send commands and request status from a site. Each SiteProxy tracks the components on that remote site.

On Core 3.3 and later, a site calls `validate_command(code, arguments)` before sending
`MessageAck`. A custom component can reject invalid arguments here by raising
`RSMP::MessageRejected`. Validation must leave the component state unchanged.
After acknowledgement the site calls `handle_command`. If execution times out or raises
an RSMP peer message error, the command response reports unknown values.
