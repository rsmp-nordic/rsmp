# RSMP CLI

The `rsmp` command can run a site, run a supervisor, validate config files, resolve SXL dependencies,
verify SXL manifests, generate JSON Schemas from an SXL, and print the gem version.

Use help at any level:

```console
$ rsmp help
$ rsmp help site
$ rsmp help supervisor
$ rsmp config help check
$ rsmp schema help generate
$ rsmp sxl help resolve
$ rsmp sxl help verify
```

## Quick Examples

Run a TLC site that connects to the default supervisor endpoint, `127.0.0.1:12111`:

```console
$ rsmp site
```

Run a supervisor that listens on the default port, `12111`:

```console
$ rsmp supervisor
```

Run both with explicit config files:

```console
$ rsmp supervisor --config config/supervisor.yaml
$ rsmp site --config config/tlc.yaml
```

Run a site against a specific supervisor endpoint:

```console
$ rsmp site --supervisors 192.0.2.10:12111
```

Show raw JSON messages in the log:

```console
$ rsmp site --json
$ rsmp supervisor --json
```

Write logs to a file:

```console
$ rsmp supervisor --log log/supervisor.log
$ rsmp site --log log/site.log
```

Validate config files before starting anything:

```console
$ rsmp config check config/tlc.yaml --type tlc
$ rsmp config check config/supervisor.yaml --type supervisor
```

Generate JSON Schema files from an SXL YAML file:

```console
$ rsmp schema generate --in schemas/tlc/1.3.0/source/sxl.yaml --out /tmp/tlc-schema
```

Resolve an SXL and its dependencies from local sources:

```console
$ rsmp sxl resolve schema/sxl.yaml --source ../sxl-catalog
```

Verify the resulting manifest against the same sources:

```console
$ rsmp sxl verify manifest.yaml --source ../sxl-catalog
```

## Configuration Files

Most real runs should use YAML config files. The CLI accepts `--config`, `-c`, and `--options` as aliases:

```console
$ rsmp site -c config/tlc.yaml
$ rsmp supervisor --options config/supervisor.yaml
```

CLI options override or add to settings loaded from the config file. For example, this loads `config/tlc.yaml` but changes the site id and supervisor endpoint for this run:

```console
$ rsmp site -c config/tlc.yaml --id RN+SI0420 --supervisors 127.0.0.1:13111
```

Core and SXL version overrides are command-line options.

See `documentation/configuration.md` for the YAML format.

## Commands

### `rsmp site`

Runs an RSMP site. The default site type is `tlc`, so this starts a TLC traffic controller site implementation.

```console
$ rsmp site
```

Common options:

- `--config PATH`, `-c PATH`, `--options PATH`: load site settings from a YAML file.
- `--id ID`, `-i ID`: set the site id.
- `--supervisors LIST`, `-s LIST`: set one or more supervisor endpoints.
- `--core VERSION`: set the RSMP Core version.
- `--sxls LIST`: set the SXLs announced by the site as a comma-separated `name:version` list, with one `MAJOR.MINOR.PATCH` version per SXL name.
- `--type tlc`, `-t tlc`: choose the site type. Currently `tlc` is the supported CLI type.
- `--log PATH`, `-l PATH`: write log output to a file.
- `--json`, `-j`: include raw JSON messages in the log.

The `--supervisors` option accepts a comma-separated list:

```console
$ rsmp site --supervisors 127.0.0.1:12111,192.0.2.10:12111
```

If the IP address is omitted, `127.0.0.1` is used:

```console
$ rsmp site --supervisors :13111
```

If the port is omitted, the configured site default is used:

```console
$ rsmp site --supervisors 127.0.0.1
```

Use `--sxls` to specify several SXLs for a site:

```console
$ rsmp site --sxls tlc:1.3.0,vms:1.0.0
```

`--sxls` sets one fixed version per SXL name. To enable the optional hint/reconnect testing convention,
configure ordered version lists in YAML and use `--config` without overriding those SXLs:

```yaml
core_version: '3.2.2'
sxls:
  tlc: ['1.2.1', '1.0.15', '1.2.0']
```

See [SXL hints for testing](configuration.md#sxl-hints-for-testing). This convention is not part of RSMP Core
and applies only when the initial handshake offers Core versions before 3.3.0.
For a supervisor, YAML version lists specify the accepted versions; `--sxls` replaces them with fixed versions.

Example with explicit core and SXL versions:

```console
$ rsmp site -c config/tlc.yaml --core 3.3.0 --sxls tlc:1.3.0
```

### `rsmp supervisor`

Runs an RSMP supervisor. By default it listens for site connections on port `12111`.

```console
$ rsmp supervisor
```

Common options:

- `--config PATH`, `-c PATH`, `--options PATH`: load supervisor settings from a YAML file.
- `--id ID`, `-i ID`: set the supervisor site id.
- `--ip ADDRESS`: set the listen address.
- `--port PORT`, `-p PORT`: set the listen port.
- `--core VERSION`: override the accepted RSMP Core version.
- `--sxls LIST`: override supported SXL versions as a comma-separated `name:version` list, with one `MAJOR.MINOR.PATCH` version per SXL name.
- `--log PATH`, `-l PATH`: write log output to a file.
- `--json`, `-j`: include raw JSON messages in the log.

Example:

```console
$ rsmp supervisor --ip 0.0.0.0 --port 13111 --core 3.3.0 --sxls tlc:1.3.0 --json
```

When `--core` or `--sxls` is used with the supervisor command, it overrides `default` and any configured `sites` entries for that run.

### `rsmp config check`

Validates one or more YAML config files without starting a site or supervisor.

```console
$ rsmp config check config/tlc.yaml
$ rsmp config check config/tlc.yaml config/supervisor.yaml
```

Options:

- `--type TYPE`, `-t TYPE`: choose the config type. Supported values are `auto`, `site`, `tlc`, and `supervisor`.

The default type is `auto`. Auto-detection works when the config shape is clear. If the CLI cannot infer the type, pass `--type` explicitly:

```console
$ rsmp config check config/tlc.yaml --type tlc
$ rsmp config check config/supervisor.yaml --type supervisor
```

Successful validation prints `OK` for each valid file. Invalid files print an error and the command exits with status `1`.

Common validation errors include:

- The file does not exist.
- The path is a directory.
- The file is not YAML.
- A setting has the wrong type.
- A config key is not allowed by the schema.

### `rsmp schema generate`

Generates JSON Schema files from an `sxl.yaml` file.

```console
$ rsmp schema generate --in schemas/tlc/1.3.0/source/sxl.yaml --out /tmp/tlc-schema
```

Options:

- `--in PATH`, `-i PATH`: path to the input `sxl.yaml`. Defaults to `sxl.yaml`.
- `--out PATH`, `-o PATH`: output directory. Defaults to the current directory.

The input can use either the top-level `components` or `objects` mapping. Both forms are normalized to
`components` before processing. The command
writes the generated status, command, alarm, root schema, definitions, and `sxl_index.json` files to the output directory.

Set `meta.sxl_scheme_version: 2` (an integer) for the JSON Schema input format.
Unversioned input uses the historical converter. An unsupported version fails before writing files.
In version 2, `arguments` maps each name directly to a Draft 2020-12 value schema.
Arguments are required by default. List exceptions beside `arguments`, for example
`optional: [duration]`. Inside an object-valued argument, use JSON Schema’s `properties`
and `required` keywords. Put reusable schemas under top-level `types` and
refer to them with, for example, `items: {type: alarmColor}`. Generated references resolve
within the output directory. Core aliases such as `integer_as_string` remain available.
For `integer_as_string` and `number_as_string`, put `minimum` and `maximum` directly
on the value schema. For `integer_list_as_string` and `number_list_as_string`, use
`list_as_string_items: {minimum: 0, maximum: 255}` to constrain each comma-separated
number. Both bounds are inclusive and either can be omitted. For `integer_list_as_string`,
`list_as_string_items: {enum: [0, 1, 2, 3]}` restricts each item to the exact decimal
spelling of a listed integer. For example, `"0,3"` is valid and `"0,03"` is invalid.
For `string_list_as_string`,
use `list_as_string_items: {enum: [operator_panel, forced]}` to list the allowed
strings for each item. For example, `"operator_panel,forced"` is valid. Commas
separate items on the wire and cannot appear inside an enum value.

Use `list_as_string_items: {pattern: '^[0-9]{1,2}-[0-9]{1,2}-[0-9]{1,2}$'}`
to check the format of each dynamic-band entry. This accepts `"1-1-12,1-3-5"`
and the empty list `""`. A trailing comma introduces an empty entry, which fails
this pattern. Item patterns support ordinary regex groups, classes, anchors,
alternation and quantifiers. Lookarounds, named groups and backreferences are
unsupported. JSON arrays use standard `items`.

A top-level SXL `prefix` qualifies component types and message codes. For example, with
`prefix: road/`, a `plan/current` status on `controller` is addressed as `road/plan/current`
on a `road/controller` component. The generated index records this ownership. Sites and
supervisors check it when the component type is known. Importing two definitions of the same
qualified message code fails and reports both declaration locations.

If the input file is missing, the command prints an error and exits with status `1`.

### `rsmp sxl resolve`

Resolves direct and transitive SXL dependencies, checks for conflicting component types and message codes,
and writes a manifest:

```console
$ rsmp sxl resolve schema/sxl.yaml --source ../sxl-catalog
```

Roots can be SXL YAML paths or `name:requirement` specifications. Several roots can be supplied
for a site SXL list:

```console
$ rsmp sxl resolve traffic_light_controller:~1.3 public_priority:2.1.0 \
    --source ../sxl-catalog --out site-manifest.yaml
```

Quote a requirement when it contains spaces:

```console
$ rsmp sxl resolve 'traffic_light_controller:>=1.3.0 and <2.0.0' --source ../sxl-catalog
```

Source arguments can be individual YAML files or directories. Directories are searched recursively for files
named `sxl.yaml` or `sxl.yml`. Every source must use top-level `meta`, optional `prefix`, optional
`dependencies`, and either `components` or `objects`. Both input forms are normalized to `components`.
Sources are indexed by exact `meta.name` and `meta.version`.

Options:

- `--source PATH...`, `-s PATH...`: one or more local source files or directories.
- `--out PATH`, `-o PATH`: manifest output path. Defaults to `manifest.yaml`.
- `--format VERSION`: RSMP Core version written as `meta.format`. Defaults to the latest Core version bundled with the gem.
- `--force`, `-f`: replace an existing output file. Without this option, existing files are preserved and the command fails.

The resolver supports exact versions, `>`, `>=`, `<`, `<=`, `~`, and two comparisons joined by `and`. It tries
available versions newest first, rejects unsatisfied requirements and dependency cycles, applies each SXL prefix,
and rejects component types or message codes defined by more than one resolved SXL. For non-zero major versions,
`~1.3` means `>=1.3.0 and <2.0.0`. A major-zero compatibility requirement must include all three parts and is exact,
for example `~0.3.1` matches only `0.3.1`.

### `rsmp sxl verify`

Verifies a manifest against locally supplied SXL sources:

```console
$ rsmp sxl verify manifest.yaml --source ../sxl-catalog
```

The manifest defaults to `manifest.yaml`. `--source PATH...` has the same meaning as for `sxl resolve`.
Verification checks the manifest shape and metadata, natural name order, availability of every exact SXL version,
the complete dependency closure and version requirements, dependency cycles, Core-format compatibility, and component
or message-code conflicts. A valid manifest prints `OK`; a failure prints an error and exits with status `1`.

Because the manifest format records only exact resolved versions and does not distinguish roots from dependencies,
verification checks validity but cannot determine whether the manifest still selects the newest versions in a changed
source catalogue. Run `sxl resolve` again to refresh version selection.

### `rsmp version`

Prints the installed `rsmp` gem version:

```console
$ rsmp version
```

## Exit Status

Commands return status `0` on success. Validation and argument errors return a non-zero status.

Long-running commands such as `rsmp site` and `rsmp supervisor` run until interrupted or until startup fails.
