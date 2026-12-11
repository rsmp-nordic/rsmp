# rsmp
This is a Ruby implementation of the RSMP protocol, including:
 - RSMP classes that can be used to build tests or other RSMP tools
 - Command-line tools for quickly running RSMP supervisors or sites and viewing exchanged messages
 - Vendored RSMP Core and SXL JSON Schemas, including Core 3.3.0 and TLC SXL 1.3.0

## Installation
You need Ruby 3.4 or later.

Install required gems:

```console
$ gem install bundler
$ bundle
```

## Usage
### Site and Supervisor
The RSMP::Site and RSMP::Supervisor classes can be used to run a RSMP site.

```ruby
require 'rsmp'
Async do |task|
  site = RSMP::Site.new
  site.start(parent: task)
  site.wait
end
```

```ruby
require 'rsmp'
Async do |task|
  supervisor = RSMP::Supervisor.new
  supervisor.start(parent: task)
  supervisor.wait
end
```

By default, a site will try to connect to a single supervisor on localhost 127.0.0.1, port 12111. By default, a supervisor will listen for sites on port 12111 and accept any site.

### Site configuration

Pass endpoint settings and logger settings separately. The CLI and options classes validate YAML configuration against the same schemas.

<!-- example: examples/site_configuration.rb -->
```ruby
require 'rsmp'

settings = {
  'site_id' => 'RN+SI0001',
  'supervisors' => [{ 'ip' => '127.0.0.1', 'port' => 12_111 }]
}
site = RSMP::Site.new(site_settings: settings, log_settings: { 'json' => true })
puts site.site_id
```

### Concurrency

RSMP uses Async tasks for socket I/O and timers. A node's `task` owns its connections and background work. Start the node under the current task and call `stop` to release it. This example starts a site without any configured peers.

<!-- example: examples/concurrency.rb -->
```ruby
require 'rsmp'

Sync do |task|
  site = RSMP::Site.new(site_settings: { 'supervisors' => [] }, log_settings: { 'active' => false })
  site.start(parent: task)
  puts site.task.status
ensure
  site&.stop
end
```

### Archive and Logging

Pass the same archive and logger to several nodes to capture their events in insertion order. Set `active` to false to suppress live output. The archive still records events, and `dump` returns the formatted text.

<!-- example: examples/archive_and_logging.rb -->
```ruby
require 'rsmp'

archive = RSMP::Archive.new
logger = RSMP::Logger.new('active' => false, 'author' => true)
site = RSMP::Site.new(archive: archive, logger: logger)
supervisor = RSMP::Supervisor.new(archive: archive, logger: logger)
site.log('Site configured')
supervisor.log('Supervisor configured')
puts logger.dump(archive)
```

### JSON Schema validation
All messages sent and received are validated against the vendored RSMP JSON Schemas maintained in
the RSMP Core and SXL source repositories.

The test tools support RSMP Core from **3.1.2** and the TLC SXL from **1.0.7**. The gem bundles these versions:

| Specification | Released versions | Draft snapshot |
| --- | --- | --- |
| RSMP Core | 3.1.2–3.1.5, 3.2.0–3.2.2 | 3.3.0 |
| TLC SXL | 1.0.7–1.0.10, 1.0.13–1.0.15, 1.1.0, 1.2.0, 1.2.1 | 1.3.0 |

TLC 1.0.11 and 1.0.12 were unreleased. Each bundled TLC version declares its minimum compatible Core version in its source YAML.

Core and SXL schemas are selected with a flat map:

```ruby
validation = RSMP::Schema.validate(message, {
  core: '3.3.0',
  tlc: '1.3.0'
})
warn validation.message if validation.invalid?
```

Finite operations such as waits, sends, and response collection return
`RSMP::Result`. Expected peer, transport, and timeout failures are values;
unexpected implementation errors still propagate with their original
backtraces. See [finite operations and collection](documentation/collecting_message.md)
and [Async task ownership](documentation/tasks.md).

Sites and supervisors configure one or more SXLs with `sxls`:

```yaml
sxls:
  tlc: '1.3.0'
```

Each SXL name has a configured version string or an ordered list of versions in `MAJOR.MINOR.PATCH` form.
Supervisors accept only matching SXL versions; legacy equipment may use an equivalent spelling such as `1.2` for `1.2.0`.
On sites, a list starts with its first version and enables [SXL hints for testing](documentation/configuration.md#sxl-hints-for-testing)
when the handshake offers only Core versions before 3.3.0.
Hint-based reconnects are a testing convention, not part of the RSMP Core specification.

See [configuration](documentation/configuration.md) for connection-role examples and other YAML settings.

## Command-line tool
Tools for easily running RSMP supervisors and sites. The binary is called ```rsmp```.

It also provides SXL dependency and manifest tooling:

```console
$ rsmp sxl resolve path/to/sxl.yaml --source path/to/sxl-catalog
$ rsmp sxl verify manifest.yaml --source path/to/sxl-catalog
```

See [the CLI reference](documentation/cli.md#rsmp-sxl-resolve) for source layout, requirement syntax, and options.

The ```supervisor``` command will start an RSMP supervisor, which sites can connect to:

```console
% rsmp supervisor
2019-11-11 12:21:55 UTC                            Starting supervisor RN+SU0001 on port 12111
2019-11-11 12:22:00 UTC                            Site connected from 127.0.0.1:50098
2019-11-11 12:22:00 UTC  RN+SI0001      -->  792f  Received Version message for sites [RN+SI0001] using RSMP 3.1.4
2019-11-11 12:22:00 UTC  RN+SI0001      <--  e70e  Sent Version
2019-11-11 12:22:00 UTC  RN+SI0001                 Connection to site RN+SI0001 established
2019-11-11 12:22:00 UTC  RN+SI0001                 Adding component C1 to site RN+SI0001
2019-11-11 12:22:00 UTC  RN+SI0001  C1  -->  8280  Received AggregatedStatus status for component C1 []
```

The ```site``` command will start an RSMP site, which will try to connect to one or more supervisor. Here's an example of the site connecting to a Ruby supervisor:

```console
% rsmp site
2019-11-11 12:22:00 UTC                            Starting site RN+SI0001
2019-11-11 12:22:00 UTC                            Connecting to supervisor at 127.0.0.1:12111
2019-11-11 12:22:00 UTC                 <--  792f  Sent Version
2019-11-11 12:22:00 UTC  RN+SU0001      -->  e70e  Received Version message, using RSMP 3.1.4
2019-11-11 12:22:00 UTC  RN+SU0001                 Connection to supervisor established
2019-11-11 12:22:00 UTC  RN+SU0001  C1  <--  8280  Sent AggregatedStatus
```


The CLI defaults to the `tlc` site type. Configure its signal groups in the site configuration file. Message validation uses the negotiated Core version and accepted SXLs.

### CLI help and options.
Use ```--help <command>``` to get a list of available options.

Use ```--config <path>``` or ```--options <path>``` to point to a .yaml config file, controlling things like IP adresses, ports, and log output. Examples of config files can be found the folder ```config/```.

## Tests

Run a README example locally with `bundle exec ruby examples/site_configuration.rb`.
Edit the Ruby files in `examples/`, then run `bundle exec rake readme:update` to refresh
their code blocks. Each block has an HTML comment naming its source file. CI runs
`bundle exec rake readme:check` to verify they match.

### Sus
Sus tests are located in test/. Socket tests use isolated loopback listeners with OS-assigned ports. CLI tests exercise both Thor and the installed entry point.

Note that these tests are NOT intended for testing external equipment or systems. The tests are for validating the code in this repository. To test external equipment or systems use the rsmp_validator tool.

```console
$ bundle exec sus
301 passed out of 301 total (830 assertions)

```
