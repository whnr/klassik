# CI and release workflows

Details of the workflows. `AGENTS.md` keeps the rules that every agent needs.

## CI report

Every workflow uploads `ci-summary`, which contains `ci-summary.json`, after its other jobs finish.
The report lists each job result, failed steps, and four error lines per failed step.
It compares warnings by source file and message. Line changes do not create warnings.
Repeated output counts once. Separate source locations count separately.
The report combines logs with warning annotations, so a shortened build report loses no warnings.
It also names the `screens` artifact and lists failed or recovered walk attempts, with their required flag.
Known runner errors retain their classification. They do not fail the warning gate.
A test runner that did not launch leaves no named test. The retry uses the original selection. For a unit test host, FrontBoard must report that the app is unknown. When the retry passes every requested test, `scripts/screens.sh` prints the notice "Runner launch failure in <bundle>, retried".
The gate ignores the retry warning of that bundle only with this notice. A manual rerun or a flaky test in the same log still fails the gate.
An attempt in which the job got no runner and ran no step is not a try. The next attempt that runs steps is then the first try, and the runner error exception applies to it.
The gate needs proof from the GitHub record of every earlier attempt: the job is cancelled or skipped, with no runner and no step. Without this proof the attempt counts as a rerun.
The report records manual run attempts separately.
A GitHub annotation with no source file whose text starts `Failed to restore:` or `Failed to save:` comes from actions/cache. The gate ignores it. A compiler line or a log line with that text still counts.
The report lists at most 50 warnings per list. Each count stays whole.
GitHub can list a finished job as running for some seconds. The report then reads the job list again, for one minute at most. A job that still has no conclusion fails the gate.
A completed job with an empty log, and a run that reads zero jobs, fail the gate.

The `new-warnings-vs-main` check compares PR warnings with the latest green main run of the same workflow.
It fails for any added warning, even when the total count stays equal.
Test PRs compile both their base and their merged head without cached DerivedData.
The `compiler-baseline` job supplies source warnings from the base, including Release warnings when the plan requests Release.
The gate compares source warnings with this fresh base and other CI warnings with green main.
A missing or failed compiler baseline fails the gate.
This adds a base compile to each Test PR. It prevents cached files from hiding existing warnings.
It also removes cached head products, which increases head compilation time.

The 2026-11-30 CI logs give these `build` phase times from `scripts/screens.sh`:

| Head products | Time | CI evidence |
| --- | --- | --- |
| Cached, exact primary key hit | 3m41s (221s) | [Build job](https://github.com/whnr/klassik/actions/runs/46382423210/job/141725112448) |
| Fresh, first head | 6m04s (364s) | [Build job, attempt 2](https://github.com/whnr/klassik/actions/runs/46386379070/job/141741442833) |
| Fresh, review fix | 7m31s (451s) | [Build job](https://github.com/whnr/klassik/actions/runs/46392539855/job/141759118757) |

All three used identical app sources, tests, project settings and build commands.
They used Xcode 27.2 and image `xcode-27-arm64` version `20261123.0387.2`.
The fresh heads took 2m23s and 3m50s longer than the cached head.
These are separate runner observations, not a controlled benchmark or a guaranteed cache saving.
The phase excludes cache transfer, setup, simulator boot waits and test execution.
The separate base job took 3m35s in the first run; that is job duration, not a head phase measurement.

A covered main merge inherits compiler warnings from its green PR run.
A skipped Lab build inherits warnings from its preceding green main run.
A Test PR that skipped the app build has no compiler output, so it needs no compiler baseline.
A rerun of a run stores one more `ci-summary`. The gate reads the newest complete one, and fails when none is complete.
An unreadable job log or baseline fails the check. The report records the collection error.
Cancelled jobs without steps report “no Mac runner, GitHub cancelled the job” when GitHub annotates failed hosted runner acquisition.
The report names each job in its summary and error annotation; the run stays red.
The collector reads legacy main logs, so the first PR needs no baseline seed.

Read this report first. Open a job log only to investigate a failure.
The report adds no walk, build, release, or version rule.

## Test workflow

- `.github/workflows/test.yml` runs `scripts/lint.sh` on Linux, then unit, library sync and gapless tests on `xcode-27` with Xcode 27.2 against fixture Navidrome. It runs on `main` and `ci` pushes and pull requests, except changes that only touch documentation (`**.md`, `LICENSE`, `docs/**`) or the Playback Lab (`KlassikLab/**`, `KlassikLabTests/**`, `lab.yml`, `testflight-lab.yml`), and manual requests. Main pushes run no Release launch check and no UI walk. They skip build and unit tests when the merge adds nothing to a green PR head. A pull request that changes no file of the app build (`BUILD_PATHS`, `BUILD_FILES` and `BUILD_PATTERNS` in `scripts/build_plan.py`) skips `build` and `compiler-baseline`. Its `test` job passes when the Linux jobs that `build` needs pass. A release title or a `[ui: ...]` line always builds. Such a run proves no build, so its merge to main builds. Pull requests run the Release launch check only with a release title, and TestFlight takes a commit only with a Release launch that passed on it or on its release PR head. Nightly runs walk all groups on main and run the `measure` job (see below). A feature release PR titled `Release Klassik x.y.0` walks all groups. A patch release PR (`Release Klassik x.y.z`, z > 0, equal to `MARKETING_VERSION` in its `project.yml`) and other pull requests walk only requested areas. A release title without a clear x.y.z version walks all groups. The legacy `ci` branch still walks all groups. The walk uploads the screenshots as artifact `screens`. Each walk group also keeps the debug request log of its fixture server as `navidrome.log` in `walk-<group>`.
- The walk has seven groups: `playback-queue`, `playback-overlay`, `playback-controls`, `places-search`, `browse-pages`, `settings-timeline` and `onboarding-language`. The last one also holds the tips, the Chronology and the two longest timeline tests. Groups that share a class split its methods by measured time (`SHARDS` in `scripts/screen_report.py`). A new test goes to the group that lists no methods for its class. A failed test is never retried when an assertion failed. Only a failure of the simulator or the test runner (crash, lost connection, boot) earns one more run, of the failed tests and of the tests that never ran, never of the whole group. The job fails unless every requested test has a passed result. A test that fails and then passes this way is reported as flaky in the job summary, and it gets a bead. Reports name failed tests, count attempts, and retain first failures. Result bundles remain available after recovered retries. A failed attempt whose message names a simulator or runner error counts as a runner error, not a failed test (`RUNNER_ERRORS` in `scripts/screen_report.py`, each with a reason): "Failed to terminate" (the app cannot be terminated) and "does not have a process ID" (the app process is lost). Its in-run retry does not block the merge, and the summary lists it as "Runner error, retried". A failed check inside the app (an assertion, a timeout on app state) still blocks, also when it passes on a retry, and a manual job rerun still counts as a retry, unless no earlier attempt of the job ran a step.

- A walk watches the launch output and crash reports of the app for a missing system library with `no dyld cache`. This proof names the runner error "Simulator missing dyld cache". The walk interrupts xcodebuild when the proof appears and gives it 60 seconds to stop. It uses the existing retry on a new simulator of the same model and runtime. It compares all requested test identifiers with the first attempt and retry results. If the interruption leaves no readable bundle, explicit XCTest completions in the raw log count as first-attempt results. The log retains the proof and both attempts. An earlier app crash or a failed check still fails the walk. A crash report with a Klassik or engine frame cannot prove the dyld error. The message "is not running" alone is a failed test. The 55-minute job limit still applies.
- A walk group has 43 minutes across both attempts. The deadline interrupts xcodebuild and gives it 60 seconds to close the result bundle. It reports the active test and elapsed time as a failed check without retry. The 55-minute job limit leaves time for setup, shutdown and artifact upload.

## Preview and measure

- `.github/workflows/preview.yml` publishes the specimen of every push. It comments the preview links on a PR only when the PR diff touches `design/specimen/`.
- `/c/<sha>/` links stay for every commit of an open PR of that kind. Other commit folders stay only while they are among the newest `KEEP_COMMITS`. So a link in a merged or closed PR expires. A run also restores a missing head folder of an open specimen PR.
- Tests that depend on runner speed run in the `measure` job, not in the PR Test job: the throughput matrix (`EarlyPlaybackMeasurementTests`, over five minutes) and every wall-clock limit of a unit test (`LatencyLimits.enforced`, set by `KLASSIK_LATENCY_LIMITS=1`: first PCM, range wait, portrait load, render start). The PR keeps the byte checks: PCM arrives before the last byte. `measure` runs on the nightly schedule, and on a manual run with input `measure`. It has `continue-on-error`: a failure shows red in the job and as an error annotation, but the run stays green. The screens baseline reads only successful nightly runs. The TestFlight gate (`build` and `test` jobs) does not depend on it.

## UI walk and screenshots

- A `[ui: playback-queue]` commit line requests only that group. Requests accept area names, group names, or both.
- The build job starts its simulator boot beside the compiler, waits for it after the build, and runs unit tests against the same products. `timings.txt` records `build-first-output` and `build-first-compile`, which locate a slow build start. Walk jobs boot during artifact setup. The Release launch check boots its simulator before building optimized products separately.
- On a run by hand, set input `ui` to the areas to walk, such as `browse,settings`, `all` (the default when the input is empty), or `false` to skip the walk. Each test of an area starts from a reset app and keeps a few screenshots. A release needs a green test run, not a passed UI walk.
- A failure of lint, fixtures, the build or a unit test always fails the run. A failed walk test fails the `test` job when it is in a requested area: an area in the `[ui: ...]` line of the head commit, or every area of a feature release PR (its title requests all). The plan job marks each walk group `required` for these. Walks of other areas, the nightly walk and manual walks report only. An assertion failure is final; only a crash, lost connection or boot failure is run once more.
- A failed walk uploads `screens` and the result bundles `screens-xcresult-<group>`. The `screens-diff` job still runs. The job summary of `test` shows the build, unit and UI results, the enforcement and the missing screenshots. It shows a tolerated failure as FAILED.
- After a UI walk, job `screens-diff` compares each screenshot with the newest usable walk on the same branch, else with the newest green nightly walk on `main`. A walk is usable when its `screens` artifact holds screenshots. A run is never its own baseline. The job runs when screenshots exist. Differences never fail the run. Its job summary gives the baseline and the counts of new, changed, same and missing screens. Download artifact `screens-diff` through the GitHub REST API and read `diff.md`. Look at the `-diff.png` of each new or large screen. Look at a small screen only if the push changed it.
- A test run keeps the raw xcodebuild log of each test group (`unit.log`, `screens.log`) in artifact `build-report` or `walk-<group>`, and adds the console of the result bundle as `*-console.txt` when the bundle holds one. The job summary counts the lines with a crash or runtime-warning sign. The job summary of `test` gives the time of each phase: project, simulator, build, boot (the wait after the build), test, ui, export.

## TestFlight

- `.github/workflows/testflight.yml` runs by hand. It requires a successful `test.yml` run that covers the commit. `scripts/green_test_gate.py` counts a run as green only when its `build` and `test` jobs passed. It accepts the commit's own green run, or the green run of the PR head that a merge commit adds nothing to, or the newest earlier commit with a green run when every later commit changes only ignored paths (documentation, “What to Test”) and the `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION` lines of `project.yml`. Any other change, also elsewhere in `project.yml`, needs its own green run. A merge adds nothing when it has the tree of its PR head and main had not moved past that head. A run or history that the gate cannot read blocks. It archives without signing, signs at export with the App Store Connect API key, and uploads with `altool`. A daily run uploads again when the newest build is 85 days old, because TestFlight builds expire after 90 days.
- `scripts/testflight_notes.py --check` rejects version mismatches, excess length, more than 150 words, numbered checks, bead IDs, unambiguous development terms, and a line repeated from the newest release tag's notes. `--release-summary` prints the text for the GitHub release Summary.
- When the notes job cannot list its build, it prints the newest builds that Apple lists for the app: build number, version, state, upload date and expiry. It ends the wait early when that list shows an expired processing build, or Apple lists a later build for 15 minutes. A build that only the sorted list shows is used, and the log says so.
- `.github/workflows/testflight-notes.yml` runs this narrow backstop and its tests on every PR and `main` push.
- `testflight.yml` validates notes before its macOS job. `scripts/testflight_notes.py` sets them after upload.
- The `notes` job polls up to 60 minutes, because Apple needs about 32 minutes to process a build. It prints the processing state on every poll, retries a transient 401, 429 or 5xx, and stops at once on state `INVALID` or `FAILED`.
- Recovery when the `notes` job failed after a good upload: start `testflight.yml` by hand on the release tag or the merge commit of the uploaded build, with input `notes_build` set to that build number. The version check of `scripts/testflight_notes.py` then matches. Only the `notes` job runs; `due`, `upload` and `release` skip.
- `.github/workflows/testflight-feedback.yml` runs daily at 06:00 UTC and by hand. It checks the API key secrets (`scripts/asc_check.py`), then lists the new TestFlight notes. The repository is public, so its log and artifacts hold no tester data: only submission IDs, counts and device data. The box-side filer fetches note text, screenshots and crash logs by ID from App Store Connect.
- Repository secrets: `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (the text of the `.p8` key). Bundle ID: `de.whnr.klassik`.
- Optional repository secrets: `KLASSIK_SAMPLE_SERVER_URL`, `KLASSIK_SAMPLE_SERVER_USERNAME` and `KLASSIK_SAMPLE_SERVER_PASSWORD`, the login of the sample server. `scripts/sample_server.py` writes them to `Config/SampleServer.xcconfig`, which Git ignores, and the build puts them into Info.plist. Unless all three are set, Welcome shows no Try the Sample Server. Anyone with the app can read them, so the account reads only and nothing else uses its password. The walk build gets the fixture login the same way.

## Playback Lab

- `.github/workflows/lab.yml` builds the `KlassikLab` scheme and runs `KlassikLabTests` on `xcode-27`, with no walk and no fixture server. It runs for changes to `KlassikLab`, `KlassikEngine` and `project.yml`; its `plan` job skips the macOS build when `project.yml` changed only in its version lines (`scripts/lab_plan.py`). `lint` checks the Lab code, because Test skips Lab-only changes. `.github/workflows/testflight-lab.yml` runs by hand and after every Lab run on `main` whose `lab` job passed (a run whose job was skipped uploads nothing; pull requests start nothing), needs a green `lab` job on the commit or on the newest earlier commit when every commit since changes only version lines and files outside the Lab (`lab_plan.py gate`), and uploads the Lab with the same secrets as Klassik. It makes no tag, release or What to Test text. Neither workflow changes the Klassik gate.
- `docs/library-setup/` documents the stored Library setup: `schema.json` (JSON Schema), `example.json` and a README. `scripts/library_setup_check.py` checks the schema, the example and the Swift enum names; the `library-setup` job of `test.yml` runs it, and runs it on a bad example that must fail. A format change edits the schema, the example and `LibrarySetup.version` together.

## Releases

- The TestFlight workflow creates the GitHub release on the new tag (job `release`). Nobody writes the body. The Summary is the output of `scripts/testflight_notes.py --release-summary`. Changes lists the PRs merged since the previous tag as Added, Changed, Fixed and Removed with PR links (`scripts/github_release.py`). A PR label `added`, `changed`, `fixed` or `removed` picks the group; otherwise the first word of the PR title does. Set the label when the title does not start with Add, Fix, Remove or a similar verb. A failed job fails the run: read it, fix the cause, and rerun the job. An existing release stays unchanged.
