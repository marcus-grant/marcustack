# TODO

marcustack is the orchestration layer for the personal-site stack.
See `v01.md` for the MVP plan and the longer-form context.

## Conventions

- Markdown line width under 80 characters.
- No em dashes anywhere; use a period and a new sentence instead.
- ASCII only; no Unicode.
- Sentence-ending punctuation (`.`, `!`, `?`) always ends a line.
- TDD wherever behavior is deterministic.
- Tests run via `just test` (bats-core).
- Lint via `just lint` (shellcheck).
- All tasks invoked through `just`.
- License: GPL-3.0.
- Versioning: semver.

## Planned PRs

PRs land in order unless explicitly noted.
Each PR is small enough to read in one sitting and ships one cohesive
chunk of behavior.

### Content staging for personal-site

personal-site's renderer consumes `CONTENT_PATH` and nothing else.
Syncing content and deploying belong to marcustack.

- A stage resolves the pinned ref of the content repo.
- It stages that content and passes `CONTENT_PATH` to the renderer.
- personal-site's own docs still give the renderer a sync script.
  - They also give it a deploy recipe.
  - Fixing those is the renderer's job, not this repo's.

### Deploy personal-site to its own zone

- personal-site deploys to its own storage zone.
  - `tofu/personal.tf` creates it, with an edge rule for `/origin-test/`.
  - It gets no pull zone of its own.
  - `marcusgrant.se` stays on the pull zone that serves the galleries.
- A deploy stage uploads personal-site's output to that zone.
- The edge rule widens to every other address on `marcusgrant.se`.
  - `/gallery/`, `/galleries/` and `/pics/` stay on the gallery's zones,
    - and so does everything below them.
  - It covers `marcusgrant.se` only.
    - The pull zone also answers on its older hostname.
    - That hostname keeps serving just the galleries.
  - Write each exclusion in full: `*://marcusgrant.se/gallery/*`.
    - A bare `*/gallery/*` also matches deeper paths.
    - `/post/gallery/` is one.
- personal-site builds the `/gallery/` list page.
  - It is stored in the gallery's site zone, not personal-site's.
- `www` redirects to the apex.
- The front page redirect to the wedding gallery is disabled.
  - It is not deleted, because `just tofu-apply` refuses deletes.
- Its HTML revalidates at the edge, as the gallery's does.

### Rename the pull zone config keys

- `site_pullzone_id` and `site_pullzone_name` are misleading.
  - They read as if they belong to the gallery's site zone.
  - That is a storage zone.
- That pull zone serves the whole domain.
  - `domain_pullzone_*` is one candidate; the name is open.
- The rename covers:
  - the config keys,
  - the OpenTofu variables,
  - the tests,
  - and the local config.
- It changes nothing on Bunny.

### Move OpenTofu state to Bunny storage

OpenTofu's state file records the ID of every resource it manages.
It starts as one encrypted file under `~/.config/marcustack/`,
on the maintainer's laptop.
A machine without that state would try to create every record again.

- Until this lands, only that laptop runs `tofu plan` or `tofu apply`.
- Deferred, but not for long: tentatively three or four PRs from now.
  - Its exact place in the queue is open.
  - It lands before any second machine runs either command.
    - That includes a CI/CD server.
- The state moves to a private Bunny storage zone of its own.
  - It uses OpenTofu's S3 backend.
  - No pull zone is attached, so the state is never served publicly.
  - OpenTofu still encrypts the state before uploading it.
- Settle these before the zone holds the real state:
  - Whether locking works.
    - OpenTofu's S3 lock needs uploads that fail if the file exists.
    - Bunny's S3 documentation does not list that for uploads.
    - Test it with two simultaneous uploads to one unused name.
      - Exactly one of them must succeed.
    - If both succeed, only one machine may ever run `tofu apply`.
  - How a backup copy is made before each apply.
    - Bunny's S3 storage keeps no older versions of a file.
- `tofu init -migrate-state` copies the existing state across.
- Secrets handling: the maintainer executes this one.

### Decide how to secure the domain

A discussion before any change.
Nothing is decided yet.

- DNSSEC is one topic.
  - It signs the whole zone, records marcustack does not own included.
  - A key mismatch at the registrar would stop every name resolving.
  - So the change needs a way in that does not depend on the domain.

### Set the real Bluesky identity

The `_atproto` record holds a placeholder.

- Replace its value with `did=` and the account's DID.
- Apply it, then confirm that Bluesky accepts the handle.

### Richer CLI output

Deferred. What `ft/output-modes` left undone.

- Lines still printed directly, not through `output_emit`:
  - config loading errors, printed before `output_init` runs,
  - the two `STAGE_RUN_DIR` errors in `run_stage`,
  - the edge check's own lines,
  - the DNS check's and the OpenTofu recipes' lines.
- `--no-color` does not reach `check-jsonschema`.
  - It still prints colour on a terminal.
- rclone's log lines carry local time, while marcustack's are UTC.
  - In log mode, `--log-format date,time,UTC` would align them.
- A `--verbose` flag that shows everything unfiltered.
  - For debugging, or for logging to a safe destination.
  - Unfiltered output names the zone.
    - It is never relayed, pasted or copied anywhere.
- Possibly more colour and better layout, in the terminal renderer.
- This is one input to the open question:
  - whether to port parts of marcustack to Python.
  - When this lands, report to the director for the ecosystem.
    - We need to further the discussion of pro vs con of Python vs shell.
    - The director should provide a block of text for us to save to:
      - ecosystem.md or this TODO doc.

### Deployment status command

Nothing records what is on the CDN; the zone listing is the only truth.
pics is write-once, so mistakes accumulate there permanently.

- A read-only dry run against the zone listings.
  - Reports per directory what a deploy would put, delete, and skip.
  - Transfers nothing.
- It is the enumerated pre-flight list that `doc/QA.md` requires
  - before any deploy that can delete or overwrite live content.
- Built on `rclone sync --dry-run --checksum`.
  - Site zone first.
  - Pics zone when it moves to S3, with the same command.
  - No curl-based version: it would be thrown away at that move.

### Deployment manifest and prune

Superseded content-addressed files accumulate in the site zone.
A deploy uploads new names but nothing tracks when old ones went out.

- A manifest written at deploy time.
  - What is online, and when each artifact was superseded.
  - A zone listing knows what is online; only history knows when.
- A prune job removes superseded artifacts after a retention window.
  - The window must outlive any page a browser may still hold.
  - A tab left open for a day sets the floor.
  - This argues against aggressive cleanup.
- Hard scope: the site zone only, never the pics zone.
  - Re-uploading pics content over a home link is a slow restore.
- Open, to discuss before it is built: Python instead of shell.
  - It needs structured state written at deploy time,
  - compared across history with timestamps and retention arithmetic.
  - That is where shell stops being pleasant.
  - Everything else currently planned stays in shell.

### Endpoint verification

Edge rules live in the Bunny interface, not this repository.
A rule change therefore has no commit, no diff, and no test.
Two failures came from there:
a pattern missed by piecemeal rule edits,
and a redirect loop from `%{Path.0-}/` dropping a trailing slash.
Rule text is a claim; an observed request is ground truth.
Reading rules back through Bunny's API, if it offers that,
would have caught the first failure and not the second.

- A script in this repository, run as a stage.
  - Requests each public URL form and asserts the result.
  - Read-only and needs no credentials.
    - Anyone can run it at any time.
- Config carries a named list of entries.
  - Each entry has a path and an expected status.
  - The script loops the list and reports each entry.
  - The exact shape is open; decide against the code when built.
- Redirect depth is capped, and exceeding the cap is a failure.
  - No per-entry setting; a redirect loop is always wrong.
- Coverage:
  - both the `gallery/` and `galleries/` prefixes,
  - the bare and trailing-slash forms,
  - pages and a per-photo page,
  - one URL under each rendition kind.
- Once it exists, it replaces the by-hand rung in `doc/QA.md`.
  - That rung is "Changes with no diff".
- It builds on `scripts/lib/edge.sh` and `gallery_urls`.
  - The revalidation checks already run there.

### Link verification

An explicit sync list misses any directory galleria adds.
Checking the built links catches that before upload.

- Never by requesting every link from the public site.
- The full link set is checked against files:
  - before deploy, against the local build tree, offline,
  - after deploy, against the zone listings, one per synced directory.
    - Possibly through `rclone check`.
- Links into `original` and `display` reach the pics zone by redirect.
- Edge behavior stays with "Endpoint verification", by a small sample.
  - Only a request can observe an edge rule.
- It complements that entry: the expected set comes from the build.
- Open, decided against the code:
  - the tool, possibly an existing offline link checker,
  - how links into the pics zone are represented,
  - a pipeline stage or a separate `just` recipe.

### Pin normpic through uv tool run

normpic runs from a separately installed tool,
while galleria runs at its configured tag through `uv tool run`.
The installed normpic can drift from the `[normpic]` pin in config.

- Run normpic through `uv tool run` at the configured tag.
  - The run header then reports the pin, as it does for galleria.
- Rework `normpic_schema_path` in `scripts/lib/verify.sh`.
  - It searches the installed tool's directory for the schema.
  - `uv tool run` does not populate that directory.
- Remove the test suite's dependency on an installed normpic.
  - The pipeline calls `normpic_schema_path` before any stage.
  - Without normpic installed, the script exits there.
  - The stubs never run, so a pipeline test fails.
    - "pipeline invokes normpic with per-kind dest dirs".
- Retire the `just install-normpic` recipe.

### Move the pics zone to S3

Low priority, but it will happen.
The pics zone holds originals and display copies.

- Same path the site zone took:
  - a new S3 zone, a full sync, a pull zone repoint, a purge.
- It is the slow case for curl.
  - A new collection uploads hundreds of large files sequentially.
- Once done, the curl uploader has no remaining user.
  - Unless the S3 fallback is still needed, it can then be removed.

### rclone parallel transfers

`upload_site_rclone` passes no `--transfers`, so rclone runs 4 at once.
The first full site sync took about 70 seconds; the field test at 16
took about 15.
Unchanged deploys copy nothing, so this matters only for full syncs.

- A `[deploy]` key with a default, read through `load_config`.
  - 16 matches the field test, which saw no refused requests.
- Decide whether it is worth a key before building it.

### Guard an empty zone in the rclone filter

`_rclone_redacted` builds its `sed` pattern from the zone name.
An empty zone makes `sed` fail, and all of rclone's output is lost.
`load_config` rejects an empty `site_zone`, so the pipeline never gets
there; a direct call can.

- Fail naming the missing zone before running rclone.
- A test calls it with an empty zone.

### Root URL redirect

The root of the gallery's older hostname returns 404 since the Pelican
placeholder was retired.
`marcusgrant.se` already redirects its own front page.

- An edge rule redirects the root to `gallery/wedding/`.
- It is an edge change: state it in full and verify it by requests.
  - See "Changes with no diff" in `doc/QA.md`.

### Config loading in Python

`load_config` handles every key by hand in shell: read, default,
validate, export, and near-identical tests for each.
Its awk parser reads only the simplest TOML.

- A small Python loader using `tomllib` and one table of keys.
  - Each key has a type, a default, and whether it is required.
  - One generic loop validates every key.
- The loader prints shell assignments, quoted.
  - The shell captures the output and checks the exit status first.
  - Only then does it evaluate the output.
  - `source <(...)` is ruled out: it discards a failed exit status.
  - Only names on the key table are ever printed.
- Variables are named `MARCUSTACK_CFG_*`, generated from the table.
  - Plain `MARCUSTACK_*` stays for switches the maintainer sets.
- No environment overrides of loaded values.
  - The loader reads the TOML only.
  - Blanket overrides wait for confstack.
  - A specific override may be added for a real need, deliberately.
- The loader never opens a credential file; it only builds paths.
- confstack replaces it later behind the same boundary.
- Its place in the queue is open.

### Purge on deploy

The HTML revalidation rule makes the edge fetch every page from storage.
Storage answers conditional requests with a full 200, never a 304.
So every page view downloads the page in full.

- The edge caches HTML again, and each deploy purges it.
  - Bunny's purge API takes a path prefix, such as `gallery/*`.
  - It needs the account API key, which marcustack does not hold yet.
  - Secrets handling: the maintainer executes this one.
- Pages and stylesheets stay strictly paired.
  - No page may be served naming a stylesheet the deploy removed.
  - Deploy order: new assets, then pages, then the purge.
  - Superseded assets are deleted only after the purge.
  - See "Deployment manifest and prune" for the retention window.
- The rule then drops Override Cache Time.
  - It keeps Override Browser Cache Time `0`.
  - State the new rule in full; see "Changes with no diff".
- `just edge-check` demands a 304 on repeat again.
  - Today it accepts a 200, since storage never sends a 304.

### Retire the galleries/ mirror

Every deploy mirrors gallery pages to the legacy `galleries/` prefix.
The maintainer watches its traffic for a few months first.

- Decide from observed traffic whether `galleries/` can go.
  - See "Post-MVP, dual-deploy migration" in `doc/ecosystem.md`.
- On retirement:
  - the deploy stops mirroring,
  - its `gallery_urls` entry leaves the live config,
  - edge rule patterns for `galleries/` are restated without it.

## Project housekeeping

- Restructure `doc/` into topic subdirectories
  when the flat shape stops scaling.
  Trigger: more than ~5 files, or two clearly distinct topic clusters emerge.
- File headers and license consistency.
  - New files carry a header block below the shebang:
    - a short description,
    - `Author: Marcus Grant`,
    - `Created: YYYY-MM-DD`,
    - `License: AGPL-3.0-or-later`.
  - Older scripts and tests carry none yet.
  - `LICENSE`, `README.md` and the conventions above say GPL-3.0.
  - Reconcile all of them on AGPL-3.0-or-later.
- Config readers disagree on `key=value` without spaces.
  - `_cfg_array_raw` reads it; `_cfg_get` does not.
  - Align them, or let the Python loader settle it.
- Tests touch the real environment.
  - `test/pipeline.bats` needs the real normpic schema.
    - It looks under `~/.local/share/uv`.
  - The pipeline tests write run directories into the repo's `runs/`.
  - Both should use fixtures and a temporary directory instead.
