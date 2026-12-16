> 本地产物入口已统一：普通构建用 `./script/build_and_run.sh --build-only`，运行用同一脚本不带参数。
> 应用和缓存位于非同步的 `~/Developer/HirevaArtifacts/<repository-id>/`；使用
> `python3 script/artifact_lifecycle.py paths` 查询绝对应用路径。旧 `dist/` 和时间戳目录仅是历史产物。
> 打包、证据保留、互斥与恢复规则见 [本地产物生命周期](docs/artifact-lifecycle.md)。

<div align="center">

# Hireva

### Local-First AI Interview Copilot for macOS

Real-time interview transcription, complete-question detection, evidence-grounded answer generation, and context-aware assistance in a native floating interface.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-arm64-555555?logo=apple&logoColor=white)
![Local AI](https://img.shields.io/badge/AI-Local--First-2E8B57)
![Parakeet](https://img.shields.io/badge/ASR-Parakeet-5B5FC7)
![Qwen](https://img.shields.io/badge/LLM-Qwen3.5-7A5AF8)
![Developer Preview](https://img.shields.io/badge/status-developer%20preview-orange)

</div>

## Table of Contents

- [Introduction](#introduction)
- [Why Hireva?](#why-hireva)
- [Features](#features)
- [Installation](#installation)
- [Key Features in Action](#key-features-in-action)
- [How Hireva Works](#how-hireva-works)
- [System Architecture](#system-architecture)
- [Technology Stack](#technology-stack)
- [Evidence-Grounded Assistance](#evidence-grounded-assistance)
- [Privacy & Data Flow](#privacy--data-flow)
- [For Developers](#for-developers)
- [Current Limitations](#current-limitations)
- [Contributing](#contributing)
- [License](#license)

## Introduction

Hireva is a native macOS AI interview copilot. During a live interview, it captures the microphone, system audio, or both; transcribes the selected audio; identifies complete interviewer questions; and retrieves relevant facts from the candidate's profile, CV, project evidence, opportunity context, job description, and current dialogue. It then produces concise, directly usable answer guidance in a floating assistant.

The runtime is more than a `question → LLM` bridge. Each accepted question is tied to a session, question ID, generation ID, and frozen context snapshot. Retrieved candidate and opportunity evidence is kept distinct, generated claims are checked for alignment, and stale callbacks are rejected before a card can replace the current answer or be persisted.

```text
Microphone / System Audio
        ↓
Apple Speech or Local Parakeet
        ↓
Transcript normalization and source/speaker attribution
        ↓
Question extraction and dialogue understanding
        ↓
Candidate Profile + Opportunity Context + RAG
        ↓
Question / Generation / Context Snapshot
        ↓
Local Qwen or optional DeepSeek
        ↓
Evidence and answer-alignment validation
        ↓
Floating Interview Assistant + local SQLite history
```

Hireva is built with Swift, SwiftUI, Swift Package Manager, ScreenCaptureKit, AVFoundation, Apple Speech, Swift Concurrency, GRDB, and SQLite. Its local ASR path runs NVIDIA Parakeet TDT through a bundled native `sherpa-onnx` and ONNX Runtime helper, while local answer generation uses Qwen3.5 through Ollama's streaming API. DeepSeek remains an optional cloud-backed provider for users who explicitly configure it.

Hireva is **local-first**, not local-only. The recommended Parakeet + Qwen configuration can keep interview transcription and answer generation on the Mac. Apple Speech may process captured audio on Apple servers depending on macOS and locale, while optional DeepSeek or cloud embedding providers send selected content to their configured remote services.

## Why Hireva?

### Real-time assistance

Most interview tools stop at preparation. Hireva is designed for the live conversation: capture complete questions, recognize boundaries and follow-ups, retrieve relevant personal evidence, draft a concise answer, and prepare likely follow-up points.

### Context-aware answers

Hireva combines the current question with candidate evidence, opportunity context, retrieved document chunks, and the active dialogue. The result is grounded in the interview at hand instead of being generated from the question alone.

### Local-first privacy

Local Parakeet performs speech recognition through the bundled native runtime, and local Qwen runs through the user's Ollama service. Remote generation is opt-in and remains visibly separate from the local path.

### Answer ownership

Session, question, generation, and context-snapshot identities prevent an older answer from overwriting a rapid follow-up. Superseded work may retain an audit snapshot, but it cannot become the visible answer for the newer question.

### Evidence grounding

Candidate evidence and opportunity evidence are modeled separately. Validation guards against unsupported personal claims, turning job requirements or future plans into past experience, cross-profile context bleed, and unaligned answers.

For local Qwen answers, the initial request and retries use the candidate evidence selected for the current question. For example, a result from a separate project cannot justify a metric when that project was excluded from the prompt. Project matching and claim checks use text patterns and can miss paraphrases. Review the cited sources before relying on a comparison or reported improvement.

## Features

- **🎙️ System and microphone capture** — ScreenCaptureKit and AVFoundation support **Microphone Only**, **System Audio Only**, and **Microphone + System Audio** modes.
- **📝 Two ASR paths** — use Apple Speech or the experimental local Parakeet TDT 0.6B v3 INT8 pipeline. The current Parakeet integration finalizes text at utterance boundaries; it does not claim word-by-word partial streaming.
- **🧠 Local Qwen answers** — Qwen3.5 4B runs through Ollama's cancellable NDJSON streaming API with model-thinking output hidden.
- **☁️ Optional DeepSeek** — configure a remote provider only when a cloud-backed answer path is wanted. Provider credentials are stored in macOS Keychain.
- **📚 Candidate-aware retrieval** — Candidate Profile, CV/project evidence, Opportunity Context, job-description chunks, and additional notes are retrieved into a frozen request snapshot.
- **🔒 Evidence and alignment checks** — unsupported personal claims, opportunity-to-experience conversion, future-to-past claims, answer mismatch, and context bleed are checked before publication.
- **⚡ Rapid follow-up protection** — question and generation ownership rejects stale callbacks, old-answer replacement, and duplicate suggestion publication.
- **💬 Dialogue understanding** — handles multi-part questions, follow-ups, intentional repeats, ASR partial/final reconciliation, cumulative replay suppression, small-talk suppression, and candidate/interviewer attribution.
- **🪟 Floating assistant** — presents **Say First**, **Key Points**, and **Follow-up Ready** guidance in compact, normal, or diagnostic display modes.
- **💾 Local history and diagnostics** — GRDB/SQLite stores sessions, transcript segments when enabled, detected questions, suggestion cards, context snapshots, and retrieved-evidence links. Diagnostic text capture is independently controlled.

## Prepare, Practice, Live, Recap

Use **Documents** to import TXT/Markdown, a text or scanned PDF, DOCX, or an image.
PDFKit extracts PDF text; Vision OCR handles pages without useful text and images.
ZIPFoundation reads bounded DOCX entries; paragraph, list and table locations are
retained. Review extraction warnings and the saved original, then open **Review**
to correct evidence and explicitly confirm facts. Saving an edited draft alone
is not confirmation. CV/JD imports rebuild automatic context; story-card drafts
are editable and remain separate from personal facts.
Evidence review also records personal/team contribution, completed/planned work,
simulation/hardware/production, baseline/system scope and metric conditions.
Leave unknown fields blank and use **Confirm evidence** only after reviewing them.

Open **Practice** in the sidebar, choose a task and edit its question/rubric if
needed. Answer and feedback languages are separate (English/Chinese). General
knowledge, coding and system design work without a CV. Press **Answer**, type or
use **Record Answer**, correct the transcript, then **Submit Answer**. Reference
content appears after submission. **Hint**, **Skip**, **Answer Again**, pause and
resume are explicit actions. Up to two follow-ups target missing rubric points.
Feedback quotes must match the submitted answer; subjective feedback is not a
hiring prediction. The local Qwen model must already be available; practice does
not fall back to a cloud provider or download a model.

From **Open Session / Recap**, generate a recap of saved attempts, export Markdown
or JSON, resume practice, or delete the session. Suitable knowledge attempts can
be saved as review cards; reveal after recall and explicitly rate Again/Hard/Good/
Easy. FSRS schedules recall, not design quality or job fit. Live recaps process all
saved text units and mark units without an attributed candidate answer as not
evaluable; source IDs and exact quotations are validated before saving.

In **Sessions**, open the history editor to compare original ASR with corrected
text, speaker and question boundaries. Save a new input version, then explicitly
regenerate its recap or re-evaluate the affected practice answer. Earlier results
remain marked as based on older input. A corrected/repeated answer after feedback
is still assisted; update an affected review card explicitly. With saving off,
practice stays temporary even after saving is turned back on; start a new practice
to persist future attempts. **Clear Local Data** removes internal history and
sources, while separately exported files and backups remain under your control.

Session JSON and recap Markdown exports are written to the existing local Exports folder; each export gets a unique filename.

**Prepare / Practical Tools** provides an explicit public-URL fetch, isolated
read-only SQL on the displayed synthetic schema, and a static code-review
checklist. SQL results show actual execution/error and can be attached to a
practice question. General code execution is unavailable without a configured
isolated runtime. The URL tool fetches one HTTPS page plus robots.txt, caches the
actual source, and can import excerpts as JD context. Private/reserved addresses,
redirects and IPv6-only sites are rejected; provide the final public URL. It is
not an internet search service.

Return to **Live Interview** for the existing microphone/system/both capture
modes, floating assistant and shortcuts. Only use live assistance where it is
allowed and participants know about it. Starting live capture pauses practice
and lower-priority inference. Audio source does not identify the speaker.

Implementation is broader than the acceptance completed on this machine. The
current three 102-case diagnostic rounds each reached product required recall
56/58, with raw model recall 48/58. Technical-answer and Practice quality still
fail their contracts. Three default-mode test runs and a serial control pass on
the recorded frozen source. A controlled 50+50 system-audio comparison and a
1849.876-second engineering soak completed, but neither establishes qualified
visible-GUI acceptance. Current desktop access remains blocked. See
[the current workflow acceptance record](docs/workflow-acceptance.md) for exact
source identities, denominators, timing limits and retained failures.

## Installation

### 🍎 macOS

Hireva currently ships as a source-built developer preview for Apple Silicon Macs. The app and helper retain a macOS 14 deployment target. Bundled Native Parakeet requires macOS 15.5 because ONNX Runtime 1.27.0 loads before helper startup; the app rejects this helper before spawning it on older systems. Old-system end-to-end operation remains unverified. There is no public GitHub Release asset yet.

#### Option 1 — Install from a local DMG

Build a release-configuration app without launching it, then create the DMG in
a new output directory:

```bash
git clone https://github.com/langchengg/Hireva.git
cd Hireva
HIREVA_SIGNING_MODE=adhoc HIREVA_BUILD_CONFIGURATION=release \
  ./script/build_and_run.sh --build-only
mkdir -p "$HOME/Developer/HirevaReleaseCandidates"
./scripts/package_dmg.sh "$(python3 script/artifact_lifecycle.py paths)" \
  "$HOME/Developer/HirevaReleaseCandidates/0.1.0-1-adhoc"
```

The package and its JSON provenance manifest are written to:

```text
~/Developer/HirevaReleaseCandidates/0.1.0-1-adhoc/Hireva-0.1.0-1-arm64.dmg
~/Developer/HirevaReleaseCandidates/0.1.0-1-adhoc/Hireva-0.1.0-1-arm64.manifest.json
```

1. Open `Hireva-0.1.0-1-arm64.dmg`.
2. Drag **Hireva** into the **Applications** folder.
3. Launch Hireva from Applications.
4. Complete the requested microphone and/or Screen & System Audio Recording permissions.
5. Open **Setup & Local Models** to complete local-model setup.

> **Developer Preview:** Current local DMG builds are ad-hoc signed and are not Apple-notarized public releases. Gatekeeper can therefore block a copied or downloaded build. Public distribution requires Developer ID Application signing, hardened runtime, Apple notarization, ticket stapling, and clean-Mac validation.

### Local AI Setup

The recommended local configuration is:

| Role | Recommended model | Installation |
| --- | --- | --- |
| Speech recognition | Parakeet TDT 0.6B v3 INT8 | Use **Setup & Local Models** inside Hireva |
| Answer generation | Qwen3.5 4B via Ollama | Install Ollama, then pull the model below |

```bash
ollama pull qwen3.5:4b
ollama list
```

Hireva's Local Model Manager downloads and verifies the Parakeet model under:

```text
~/Library/Application Support/Hireva/LocalModels/
```

The `.app` bundles the native Parakeet helper, `sherpa-onnx`, and ONNX Runtime libraries; users do not need to install Python or the Python `sherpa-onnx` package. Ollama and Qwen are separate installations managed by the user. See [Local Model Installation](docs/local-model-installation.md) for the pinned model identity and verification details.

### Build from Source

```bash
git clone https://github.com/langchengg/Hireva.git
cd Hireva
swift package resolve
swift test
./script/build_and_run.sh --build-only
```

Without explicit verification configuration, `--verify` uses normal product storage; it is not an isolation flag.

For macOS permission testing, use the canonical signed `.app` with its bundled resources and helpers. `python3 script/artifact_lifecycle.py paths` prints the managed output; verification builds use a separate fixed slot as shown below. Do not launch the raw SwiftPM executable as a production-like app.

## Key Features in Action

Hireva's primary workflow is exposed through native SwiftUI screens:

| Surface | What it does |
| --- | --- |
| **Home / Setup & Local Models** | Checks permissions, Parakeet runtime/model state, Ollama, and answer-provider readiness |
| **Live Interview** | Selects capture mode, starts the session, and shows transcript/question state |
| **Floating Assistant** | Keeps the current question, Say First answer, key points, and follow-up preparation visible |
| **Documents and Context** | Imports candidate evidence and opportunity context used by retrieval |
| **History and Diagnostics** | Reviews sessions, cards, provider state, retrieval provenance, and privacy-controlled runtime metadata |

## How Hireva Works

```text
┌───────────────────────────────────────────────┐
│              Interview Audio                  │
│         Microphone / System Audio             │
└───────────────────────┬───────────────────────┘
                        ↓
              Audio Capture
      ScreenCaptureKit + AVFoundation
                        ↓
             Speech Recognition
        Apple Speech / Local Parakeet
                        ↓
    Transcript normalization and reconciliation
                        ↓
       Speaker and audio-source attribution
                        ↓
       Question and dialogue understanding
                        ↓
      Candidate + Opportunity retrieval (RAG)
                        ↓
         Frozen request context snapshot
                        ↓
           Qwen / optional DeepSeek
                        ↓
       Evidence and answer-alignment checks
                        ↓
      Floating answer card + SQLite history
```

## System Architecture

| Layer | Primary implementation | Responsibility |
| --- | --- | --- |
| Application state | Live, Documents, Settings, Preparation, History/Diagnostics owners and Practice controller | AppState forwards feature state and retains application policy and UI/DB admission; AppComposition assembles focused dependencies |
| Audio capture | ScreenCaptureKit + AVFoundation | Captures system and microphone audio and preserves source identity |
| ASR providers | Apple Speech / Local Parakeet | Produces provider-attributed transcript events |
| Local ASR runtime | Native helper + sherpa-onnx + ONNX Runtime | Runs the downloaded Parakeet model without a Python release dependency |
| Transcript pipeline | Canonicalizer, reconciler, attribution policies | Normalizes ASR output and reconciles partial/final or cumulative replay events |
| Question and dialogue | Candidate pipeline, completeness gate, dialogue policy | Extracts complete interviewer questions and manages repeats, follow-ups, and suppression |
| Context retrieval | Candidate/opportunity context engine + hybrid RAG | Selects relevant evidence and freezes identity-bound context |
| Prompt and generation | Prompt context builder, coordinator, Qwen/DeepSeek clients | Streams answer content while preserving request ownership |
| Alignment | Claim validator and answer-alignment policies | Rejects unsupported, mismatched, stale, or cross-context answers |
| Persistence | GRDB + SQLite repositories | Stores sessions, questions, cards, context snapshots, evidence links, and allowed transcript data |
| Diagnostics | Runtime trace store and diagnostics views | Exposes provider, latency, retrieval, and lifecycle metadata under explicit privacy controls |

## Technology Stack

### Native macOS

- Swift and SwiftUI
- Swift Package Manager
- AppKit where window and platform integration require it
- Swift Concurrency

### Audio and Speech

- ScreenCaptureKit
- AVFoundation
- Apple Speech framework

### Local AI

- NVIDIA Parakeet TDT 0.6B v3 INT8
- sherpa-onnx 1.13.4
- ONNX Runtime 1.27.0
- Ollama
- Qwen3.5 4B

### Optional AI

- DeepSeek-compatible remote generation
- Configurable OpenAI-compatible cloud embeddings

### Data and Retrieval

- GRDB and SQLite
- Candidate Profile, project/CV evidence, and Opportunity Context
- Hybrid retrieval and frozen context snapshots

### Testing and Validation

- Swift Testing
- RuntimeSmoke and synthetic dialogue scenarios
- ThreadSanitizer and AddressSanitizer gates
- Real `.app`, ScreenCaptureKit, Parakeet, Apple Speech, Qwen, persistence, and lifecycle verification
- Release-package privacy scanning and signature verification

## Evidence-Grounded Assistance

Hireva does not simply place every document into a prompt. For each accepted question, it records and carries:

- session, transcript, question, and generation identities;
- a frozen candidate/opportunity context snapshot;
- selected candidate and opportunity evidence IDs;
- prompt-question and provider provenance;
- alignment, grounding, unsupported-claim, and context-isolation results.

This provenance supports stale-generation rejection, candidate/opportunity separation, unsupported personal-claim checks, context isolation, and persisted answer ownership. It is the core difference between Hireva and a generic `speech → chatbot` pipeline.

## Privacy & Data Flow

### Recommended local-first path

```text
Audio → bundled Parakeet runtime → local Ollama/Qwen → local GRDB/SQLite
```

Interview audio is processed locally after the Parakeet model is installed. Qwen prompts are sent to the user-managed Ollama service on loopback. Models, attachments, transcripts, and application data remain separate from the `.app` bundle.

### Other processing paths

| Choice | Data boundary |
| --- | --- |
| Apple Speech | Captured audio may be processed on Apple servers depending on macOS and locale; do not treat this path as local-only |
| DeepSeek | The prompt and selected interview context are sent over HTTPS to the configured remote provider |
| Cloud embeddings | Selected text is sent to the user-configured embedding endpoint |
| Parakeet model installation | Downloads the pinned model from trusted GitHub release hosts; interview content is not sent with the model request |

Local application data is stored under `~/Library/Application Support/Hireva/`. Provider keys are stored in macOS Keychain, not in SQLite. `Save transcripts locally` controls transcript persistence and new practice attempts, review cards, preparation caches and query results. When disabled, these new workflow results are temporary; it does not automatically delete previously saved records or imported documents. Diagnostic tracing is separate and offers **Off**, **Metadata only**, and explicit **Full text (sensitive)** modes; full-text tracing requires opt-in, and disabling transcript storage limits effective trace detail.

See [Privacy and Data Flow](docs/privacy-and-data-flow.md) for the code-derived data map and removal boundaries.

## For Developers

```bash
git clone https://github.com/langchengg/Hireva.git
cd Hireva
swift package resolve
swift build
swift test
./scripts/runtime_smoke.sh --suite all
./scripts/verify_runtime_stability.sh
./script/build_and_run.sh --build-only
HIREVA_SIGNING_MODE=adhoc HIREVA_BUILD_CONFIGURATION=release \
  ./script/build_and_run.sh --build-only
mkdir -p "$HOME/Developer/HirevaReleaseCandidates"
./scripts/package_dmg.sh "$(python3 script/artifact_lifecycle.py paths)" \
  "$HOME/Developer/HirevaReleaseCandidates/0.1.0-1-adhoc"
```

`script/build_and_run.sh` is the canonical build/sign/launch entrypoint for the SwiftPM GUI application. It publishes to the managed application path, bundles the native Parakeet runtime and required notices, and signs nested code according to the explicit signing mode. `--build-only` builds without launching; the normal run mode launches and verifies the process.

For an isolated acceptance bundle, use the fixed verification slot. A running or externally changed managed bundle is retained rather than replaced:

```bash
HIREVA_VERIFICATION_BUNDLE=1 HIREVA_BUILD_CONFIGURATION=release HIREVA_SIGNING_MODE=adhoc ./script/build_and_run.sh --build-only
HIREVA_VERIFICATION_BUNDLE=1 python3 script/artifact_lifecycle.py paths
```

To include the full Swift suite and runtime smoke tests in that verification run, use `HIREVA_VERIFICATION_BUNDLE=1 HIREVA_BUILD_CONFIGURATION=release HIREVA_SIGNING_MODE=adhoc ./scripts/verify_runtime_stability.sh`. The tests use the managed SwiftPM cache. Release packaging reserves a separate build directory for the commit.

This builds and verifies the bundle without launching it. GUI verification requires a validated synthetic scenario and external app-support/output directories; invalid explicit verification configuration fails before production startup migration. Valid verification uses in-memory credentials and its own preference suite. The normal product identifiers and credential backend remain unchanged.

VerificationOnly bundles reject missing or invalid isolation configuration before
storage bootstrap; pass a validated synthetic scenario and separate support,
output, material/cache paths and preference suite when launching. The build-only
command above does not launch the app or perform GUI acceptance.

`CFFIXED_USER_HOME` alone does not isolate CFPreferences. The recorded framework
geometry metadata and protected Hireva business preferences are compared
separately. The historical accidental production launch changed DB/preferences
bytes; its business impact remains unknown and no data was restored. Technical
answers and Practice feedback still fail semantic acceptance. Controlled system
audio reached Parakeet, local Qwen and isolated state/DB; current rendered GUI
access remains blocked. The 50+50 comparison retains all failed outputs, and the
1849.876-second soak retains all 53 attempted main questions. State publication,
process survival and software-stage latency are separate from visible and semantic
acceptance. For a serial comparison use
`swift test --disable-automatic-resolution --no-parallel`; keep default, opt-in
model and hardware results separate.

With explicit app and output paths, `scripts/package_dmg.sh` consumes the
existing signed release app, reuses the strict release validator before and
after a read-only image mount, and refuses existing output directories. It
retains the DMG and JSON provenance manifest without building, launching,
re-signing the app, notarizing, stapling, or uploading. Use a new output
directory for each candidate. The no-argument shortcut first builds the managed
release app and retains the DMG and manifest together under
`~/Developer/HirevaArtifacts/<repository-id>/release/Hireva-<version>-<build>-arm64/`;
it also refuses an existing result directory. Developer ID input
additionally requires an explicit signing identity, 10-character
`HIREVA_EXPECTED_TEAM_IDENTIFIER`, and
`HIREVA_ALLOW_DISTRIBUTION_DMG=1` operator authorization; only that mode signs
and strictly verifies the completed DMG. `script/release/notarize_release.sh`
submits the checksummed signed DMG only after separate explicit authorization,
preserves Apple's response and log, and emits a separately checksummed stapled
DMG after ticket and Gatekeeper validation. Never place a real Team ID, signing
identity, notary profile, or credential in repository files or artifact
metadata.

Useful engineering references:

- [Code Map](docs/code-map.md)
- [Release Runbook](docs/release-runbook.md)
- [Runtime Regression Checklist](docs/runtime-regression-checklist.md)
- [macOS Local Signing](docs/macos-local-signing.md)
- [Notarization Preparation](docs/notarization-prep.md)

## Current Limitations

- The app retains its macOS 14 deployment target; the bundled native ASR dependency declares a 15.5 minimum. Current acceptance ran on macOS 27, not macOS 14. Apple Silicon `arm64` is the only packaged and validated architecture.
- Local Parakeet is experimental and produces final utterance transcripts rather than true word-by-word partial ASR.
- Parakeet opportunity vocabulary is off by default. The local-model setting uses at most 32 reviewed short English skill terms from the selected opportunity on the next listening start. It uses contextual decoding, not transcript replacement; approximate tokenizer scores and word-bias regressions remain limitations. Context changes during startup cancel admission; changes during listening apply on restart.
- Ollama is a separately installed and operated local service; Qwen is not bundled in the DMG. Capture startup now makes a bounded local model-preparation request within its existing cancellation owner; this does not extend the question deadline or guarantee a warm model.
- Apple Speech availability and on-device behavior depend on macOS and locale; captured audio may be processed on Apple servers. Chinese text support does not imply Chinese ASR: the current Parakeet path has no verified Chinese support, and no WhisperKit adapter/model was installed in this change.
- Automatic routing uses a bounded local structured classifier and evidence-boundary checks, with documented misses. Claim checks and subjective feedback are not independent fact verification or calibrated hiring predictions. Explicit Practice task selection is available; see the current acceptance report for measured quality and failure counts.
- Product routing reaches its frozen exposed diagnostic gate, while technical answers and Practice feedback still fail semantic acceptance. Three final default-mode test runs and a serial control pass on the recorded frozen source; earlier aggregate failures retain their own evidence. The observed no-admitted-state rate increased from 7/50 to 8/50, so the frozen performance non-degradation gate fails. See the acceptance report for exact denominators, skips and timing limits.
- OCR does not preserve code indentation reliably or interpret diagrams. DOCX list numbering/layout may require manual review.
- Public URL fetching fails closed on private/reserved DNS results, including fake-IP VPN configurations; it does not modify system networking.
- Generic code review is a checklist, not a compiler, execution sandbox or correctness proof.
- Current DMGs are ad-hoc signed, not Developer ID signed, not notarized, and rejected by Gatekeeper as public distribution artifacts.
- Bluetooth audio-route switching and failure recovery have not yet been validated on physical Bluetooth hardware.
- DeepSeek and cloud embeddings require user-supplied configuration and transmit selected content off-device when enabled.

Historical dialogue reports apply only to their recorded configurations. They are not evidence for current changes. See [current workflow acceptance](docs/workflow-acceptance.md); public distribution remains unverified.

## Contributing

Issues and focused pull requests are welcome. Keep changes small, preserve question/generation/context ownership, add regression coverage for behavior changes, and run the targeted tests before the full validation commands above. Do not commit models, interview data, local databases, traces, credentials, `.app` bundles, or DMG files.

## License

This repository does not currently contain a project-level license file. Public source visibility alone does not grant permission to copy, modify, or redistribute the project. Open an issue with the repository owner for licensing questions; third-party component notices are documented separately in [Third-Party Licenses](docs/third-party-licenses.md).
