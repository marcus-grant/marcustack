# Ecosystem

MarcusTack is a set of small projects that together publish a personal
site and photo galleries.
This document is the current state, the order work happens in, and the
decisions that are settled.

## Critical path

The original critical path is complete:
normpic `v0.1.1`, then galleria, then the marcustack deploy.
The wedding gallery is live through it, and nothing is gated behind it.
The HTML revalidation rule is live, and galleria `v0.0.6` is deployed.
Queued work is in `doc/TODO.md`.

## Projects

- **marcustack** (shell + just): pipeline orchestrator.
  - Owns deploy, CDN, and `CONTENT_PATH` staging.
  - Deploys the live wedding gallery.
  - The site zone syncs over rclone; the pics zone uploads over curl.
- **personal-site** / **personal-site-content** (11ty):
  - renderer and content, `marcusgrant.se`.
  - Active, and live.
  - marcustack builds and deploys it with `just personal-deploy`.
    - `just personal-build` only builds it.
    - `just personal-dry-run` shows what a deploy would change.
  - It has no 404 page, so visitors see Bunny's.
  - Its MVP is static-only and CDN-only.
  - Micropub is deferred, since it needs compute.
    - It is planned in personal-site's own docs.
- **normpic** (Python): produces photo copy manifests and symlink trees.
  - `v0.1.1` published, contract frozen.
  - Active.
  - Its next release, `v0.1.2`, is for the guest gallery.
- **galleria** (Python): static gallery generator, consumes normpic manifests.
  - `v0.0.6` released, pinned, and serving the live gallery.
  - Stops at local output.
- **retro-theme** (CSS):
  - shared design system, PicoCSS base.
  - Documentation only.
  - Resumes when a second consumer exists.
- **non-committal** (Rust):
  - git-management daemon for content repos.
  - Bootstrapped, parked.
- **zk-notes**:
  - wiki content repo.
  - Rendering and search deferred.
- **depo**: `depo://` URI scheme for rich content references.
  - Independent and active.

## Settled decisions

### Content addressing

Prefix is `b3c32:`, naming the shared b3c32 library.
Unkeyed BLAKE3-120, Crockford Base32, XOF grow-only so shorter digests
are byte-prefixes of longer ones.
The library owns the vectors and conformance tests.
Consumers pin it and run a drift tripwire; they do not build vectors.
depo binds the canonical form as its durable key.

### NormPic contract

Frozen at `v0.1.1`.
The consumer surface is `doc/architecture/manifest-contract.md`,
`schema/v0.1.1.json`, and `doc/guides/manifest-integration.md`.
Variant collections are deferred in `v0.1.1`,
so one manifest describes one collection root.
Pairing happens across two manifests from two runs, matching on
`relative_path`.
`original_filename` is unpopulated by current producer paths.
Consumers must not depend on its absence.

### Stage contract

marcustack runs stages as `run_stage NAME -- CMD`.
It calls other projects through their CLI, never their task runner
recipes, so recipe renames cannot break the pipeline.
Operation parameters live in marcustack, not in the tools it calls.

### Single source of truth

Where a contract exists as both a canonical artifact and a code
definition, they drift.
The artifact is the source; the code copy is deleted or derived, and a
conformance test guards it.

### Storage split

Storage splits by asset lifecycle.
normpic-manifested originals live in a pics bucket: write-once, large,
rarely fetched.
Site output, including galleria's derived renditions, lives in a site
bucket: regenerated on build, small, frequently fetched.
The edge routes the rendition prefixes to the pics bucket.
Bucket configuration and edge routing belong to marcustack.
Galleria emits relative paths and knows nothing of buckets or
hostnames.

### personal-site and its content

- personal-site's content unit is a "post".
  - Each has one permanent URL under `/post/`.
  - The contract is in personal-site's own docs.
- marcustack gives personal-site its list of galleries as a file.
  - `GALLERY_INDEX_PATH` names the file.
  - Its shape is defined only in personal-site's repository,
    - in `doc/design/gallery-index.md`.
- marcustack builds both repositories at the refs in the local config.
  - `site_ref` and `content_ref` each name a branch, a tag or a commit hash.
  - Without them, the newest `main` is built.
- Following `main` is deliberate.
  - Both repositories change often, and every deploy is started by hand.
- Each run prints the commits it built.
  - To go back, set a ref to the commit of an earlier run.
- Content checks live in the content repo.
  - marcustack runs them as a pipeline stage.

### Guest gallery

The wedding guests' photos are the next collection.

- Filenames get a short code from the original file's hash.
- A list of codes says which photos to leave out.
  - There is one list per collection, in marcustack's config.
- normpic will run once per collection.
  - `--dest-dir` names the collection's folder.
  - Each rendition class keeps its own manifest.
- marcustack stays on normpic `v0.1.1` until it changes its calls.

### confstack

confstack may start inside marcustack before it gets its own repo.

### Review

- Work on live infrastructure, secrets or deploys uses per-commit review.
- Work that is mostly features testable in isolation can use per-PR review,
  - once the repo is set up for it.

## Deployment

marcustack owns the path from galleria's output to the CDN.
The wedding gallery is live through it.

An earlier Pelican placeholder site shared the old site zone.
It was retired deliberately when the site zone moved to S3.

- It was a placeholder; personal-site replaces it.
- Visitors reach the gallery's grid and per-photo pages, not the root.
- The root of the gallery's hostname now returns 404.

### Settled Deployment Decisions

- The storage split above.
- Variant names in config and edge routing are `original` and
  `display`, matching galleria's rendition kinds.
- Transport differs by zone.
  - The site zone syncs with rclone over Bunny's S3-compatible API.
    - One `rclone sync --checksum` per synced directory.
    - rclone's output is filtered so the zone name never prints.
  - The pics zone uploads over Bunny's HTTP storage API via curl.
  - curl stays as the site zone's deprecated fallback.
    - It retires when Bunny announces S3 as generally available.
  - rclone over FTP is ruled out.
    - Its FTP client desyncs against Bunny's daemon.
    - Every transfer errors after the 226 reply.
  - Listings carry content hashes: SHA256 over HTTP, MD5 over S3.
    - So skipping unchanged files needs no local record.
- S3 zone constraints, learned creating the site zone:
  - S3 can only be enabled when a zone is created.
  - Zones cannot be renamed, and the tier cannot change.
  - Replication regions can be added later, never removed.
  - The S3 regions offered were Frankfurt, New York and Singapore.
  - The Edge (SSD) tier requires Frankfurt as the primary region.
  - An S3 zone still accepts the HTTP storage API, so curl can use it.
- The site zone is Edge (SSD), primary Frankfurt, replicated to New York.
  - Edge suits small, frequently fetched files.
  - New York shortens cache misses for visitors in North America.
- Zone names follow `PREFIX-COMPONENT-ROLE`.
  - The prefix lives in local configuration, not in this repository.
- Three storage zones for now.
  - The site and pics zones are shared by every gallery collection;
    - each collection is a subtree keyed by collection name.
    - Zone-per-gallery is rejected as needless.
  - personal-site has the third, under "marcusgrant.se".
  - They converge later, under "Target architecture".
- Edge rules on the site pull zone, all collection-generic:
  - 302 `*/pics/*/original/*` and `*/pics/*/display/*` to the pics pull zone,
    - full path preserved.
  - 301 `*/gallery/*` & `*/galleries/*` without extension to closed-slash form.
    - Paths already ending in `/` are excluded.
    - The target is `%{Path.0-}/`, and `%{Path.0-}` drops a trailing slash,
      - so without that exclusion the slash form redirects to itself and loops.
  - HTML revalidation, in full under "HTML revalidation at the edge".
  - Trap, learned live:
    - rule conditions match the full URL including hostname,
      - so a bare `*.*` negation matches every request via the hostname's dots.
    - Anchor negative patterns past the host: `*/gallery/*.*`.

### marcusgrant.se

personal-site and the galleries are both live on this one domain.
The site pull zone answers for `marcusgrant.se` as well as its own name.
OpenTofu manages these things for that, in `tofu/`:

- the apex DNS record, which points at the pull zone,
- the hostname on the pull zone, with a managed certificate,
- personal-site's storage zone, in `tofu/personal.tf`.
  - S3 type, Edge tier, Frankfurt, replicated to New York.
    - The same as the gallery's site zone.
  - Its name lives in the local config, under `[tofu]`.
  - It has no pull zone of its own.
- an edge rule that fetches from that zone.
  - It uses Bunny's `OriginStorage` action.
    - The action takes the zone's ID first and its name second.
- two edge rules that revalidate HTML.
  - They are under "HTML revalidation at the edge".
- a 302 from the front page to `/gallery/wedding/`, which is off.
  - personal-site serves the front page.
  - The rule is kept because `just tofu-apply` refuses deletes.
    - It is also a quick way back for the front page.

The pull zone itself, its settings and the rules under "Settled
Deployment Decisions" are not managed.
Its number and name live in the local config, under `[tofu]`.

How the domain is split:

- These stay on the gallery's zones:
  - `/gallery`, without the final slash,
  - everything under `/gallery/`, `/galleries/` and `/pics/`.
- Every other address comes from personal-site's zone.
- The split covers `marcusgrant.se` only.
  - The pull zone's older hostname keeps serving just the galleries.
- The rule's exclusions name the host.
  - A bare `*/gallery/*` also matches deeper paths.
    - `/post/gallery/` is one.
- `/about` and `/about/` both return the page.
  - Bunny storage serves a folder's `index.html` for both.
  - So no redirect rule is needed.

The gallery list page, `/gallery/`, crosses that split:

- personal-site builds it, but it is stored in the gallery's site zone.
- It also shows on the pull zone's older hostname, without its styles.
  - Stylesheets are served on `marcusgrant.se` only.
  - Nothing links to it there.

`just personal-deploy` uploads in this order:

1. Everything but HTML, to personal-site's zone.
2. The HTML, to the same zone.
3. The gallery list page, alone, to the gallery's site zone.
4. A sync of personal-site's zone, which deletes what the build lacks.

- So stylesheets are in place before a page names them.
- Only the last step deletes anything.
- Neither deploy deletes the other's files.
  - The list page is copied, never synced.
  - The gallery deploy syncs only its own collection folders.

### Infrastructure under OpenTofu

Bunny resources move under OpenTofu, in `tofu/`, one at a time.
Each moves when a task first touches it.

- The maintainer runs every deploy and infrastructure change by hand.
  - A secure CI/CD pipeline comes later, likely on self-hosted Forgejo.
- Nothing destroys infrastructure automatically.
  - `just tofu-apply` refuses a plan that deletes or replaces anything.
  - A later pipeline keeps this rule.
- OpenTofu's secrets come from `pass`.
  - It is a trial for using `pass` for all of marcustack's secrets.
- State is encrypted and kept out of the repository.

### Domain and DNS

The DNS for `marcusgrant.se` is on Bunny.

- The canonical host is the apex, `https://marcusgrant.se`.
  - `www` will redirect to it; see `doc/TODO.md`.
- OpenTofu manages only marcustack's own records:
  - the apex, `www` and `_atproto`.
  - `tofu/dns-record.json` lists those that exist so far.
  - `just dns-check NAMESERVER` compares that list with live answers.
- Everything else in the zone belongs to other systems.
  - marcustack never changes it.
  - OpenTofu only looks the zone up, so no plan can reach it.
- `_atproto` is a placeholder until Bluesky is set up.
- DNSSEC is off.
  - How to secure the domain is undecided; see `doc/TODO.md`.

### HTML revalidation at the edge

Live, and verified with `just edge-check`.

- Content-addressed artifacts are immutable and cache long.
  - A new build means a new name.
- HTML is the only mutable artifact: the same URL every build.
- So HTML revalidates on every request, and everything else caches long.
- Observed when the site zone moved:
  - the edge was still serving pages older than the deployed build,
  - until the pull zone's cache was purged.

Three rules on the site pull zone do this.
The gallery's was made by hand, and is third there. In full:

```
3 Revalidate gallery HTML

Actions
  Override Cache Time            0
  Override Browser Cache Time    0

Conditions
IF ALL
  Condition matches ANY
  Request URL
    */gallery/*.html
    */galleries/*.html
    */gallery/*/
    */galleries/*/
```

OpenTofu manages the other two, in `tofu/personal.tf`.
They take the same two actions, and cover `marcusgrant.se` only:

- `personal_html` covers personal-site's pages.
  - It matches every address except those under:
    - `/css/` and `/asset/`, which cache long,
    - `/gallery/`, `/galleries/` and `/pics/`.
  - So it also covers `/gallery`, and pages without a final slash.
- `gallery_list_html` covers exactly `/gallery/`.
  - Neither of the other two rules matches that address.

What the rules do:

- Override Cache Time `0` makes the edge fetch HTML from storage on every request.
  - So no page is ever served stale after a deploy.
- Override Browser Cache Time `0` makes browsers revalidate before reusing a page.
- Storage answers conditional requests with a full 200, never a 304.
  - So every page view downloads the page in full.
  - 304s return with edge caching of HTML,
    - which waits for a purge-on-deploy stage.
- Assets keep the pull zone's default lifetime of one day.
- `just edge-check` verifies all of this, read-only,
  - for every `gallery_urls` entry in the local config,
  - and for personal-site on `marcusgrant.se`.

### Target architecture, recorded, ordering open

- Each galleria collection builds into its own tree
  - and deploys as a subtree of the same two zones.
- personal-site (11ty) deploys to its own third storage zone;
  - temporary by design.
- Possible end state:
  - all of marcusgrant.se on exactly two zones,
  - one priced for heavy write-rarely assets,
  - one fast for HTML, JS, CSS, JSON, and light renditions.
  - Documented as a possibility, not scheduled.
- Each gallery's permanent home is `marcusgrant.se/gallery/COLLECTION/`.
  - The wedding gallery is live there.
  - personal-site's `/gallery/` page lists the galleries.
  - A subdomain was rejected: it added complexity and no benefit.
- So one domain serves both personal-site and the galleries.
  - This is live; how it is split is under "marcusgrant.se".

### Post-MVP, dual-deploy migration

- The legacy `galleries/` path has live spontaneous traffic from expected regions,
  - which is the argument for a deprecation year rather than a fast cut.
- Galleria emits one build and stays ignorant of the migration.
- marcustack copies that output to two destinations.
  - The copy is live:
    - every deploy mirrors gallery pages to `galleries/COLLECTION/` on the site zone,
    - in delete mode.
  - The banner is not built yet.
- The permanent home, on `marcusgrant.se`, gets plain output, no banner.
- Legacy endpoint:
  - Same output with deprecation banner injected by script,
    - adds a fixed HTML snippet to the relevant HTML files.
  - Default assumption is every grid pagination page,
    - or simply every HTML file in the legacy copy.
  - Exact target set is decided against the code when the item is live.
- The banner announces the scheduled deprecation,
  - links to the permanent home,
  - and tells visitors to bookmark or write down the new address.
- The legacy endpoint and its bucket stay live roughly one year, then both are deleted.
- Migration ordering is the open decision;
  - nothing here is sequenced yet.

### Open, cross-project: the site navbar

- Galleria's pages sit at two depths,
  - `gallery/COLLECTION/` and `gallery/COLLECTION/pic/`,
  - and all links are relative.
- A verbatim fragment cannot carry links that resolve at both depths.
- A template override puts two projects in authority over one template set.
- Post-processing is the only mechanism that can emit depth-correct links per file,
  - and it reuses the banner injection mechanism.
- Open: whether one injector handles navbar and banner or two,
  - and whether retro-theme or personal-site owns the navbar markup.

## Content data

### Wedding gallery: EXIF timezone offset

The wedding collection carries a two-hour systemic EXIF time error.
Its photos record +00:00 as their timezone offset,
while the wedding took place in Swedish summer time, +02:00.
The clock times are correct local time; only the offset field is wrong.
The maintainer confirmed this against the day itself.
The ceremony started at 16:00 and its first photos are stamped 16:10,
consistent with a short delay.
A fix rewrites the offset to +02:00 and leaves the clock times alone.
Galleria's since-removed settings used 13 as an offset sentinel,
meaning preserve the original timezone.
The fix is unowned and post-MVP.
The analysis lived in galleria's `doc/personal-setup-notes.md`.
Recover it in a galleria clone with
`git show ddd4a6c:doc/personal-setup-notes.md`.

## Known gaps

Generated names are deterministic only where EXIF timestamps exist.
Without them, names carry run wall-clock time.
Recorded on normpic's TODO.

normpic's copy manifest write is not atomic.
A torn write fails schema validation, so it surfaces as a failed stage
and the operator reruns.
The cost is a wasted run, not corrupt data.

## Conventions

Each repo's ways of working live in its own `doc/CONTRIBUTE.md`.
Read it before working that repo.
TDD is the default everywhere.
