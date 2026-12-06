# OpenCode Zen (Console) Free Models Data Policy

## Answer
- **Gateway (OpenCode):** Prompts are passed through to upstream providers and not stored by OpenCode (except hosted agent sessions, kept 30 days after last activity), though Terms of Service allow OpenCode to use unpaid-account Content to improve Services unless from a Connected Service (https://opencode.ai/legal/privacy-policy, https://opencode.ai/legal/terms-of-service).
- **Zero-retention / no-training free models:** `deepseek-v4.1-flash-free` and `hy4-flash-free` have zero retention and no training; `subq-savant-1.4-free` has no training but retains/reviews requests for misuse; `tinsel-alpha-free` has no training but 30-day retention (https://opencode.ai/docs/console/models/).
- **Training / feedback / unknown free models:** `big-pickle`, `tidepool-alpha-free`, `seaglass-alpha-free`, `iceman-free`, `flint-40b-free` (30d retention), `nemotron-3.5-lightning-free`, and `nemotron-3.5-super-vl-free` retain/log or may train on data; `mimo-v2.6-flash-free` ("collect feedback") and `jev-1.13-free` (no privacy exception listed) are ambiguous/unknown on retention & training (https://opencode.ai/docs/console/models/).

## Evidence
- **OpenCode Console Models** (`https://opencode.ai/docs/zen/` redirects to `https://opencode.ai/docs/console/models/`, latest doc commit 2026-12-04 at `https://github.com/anomalyco/opencode/blob/dev/services/site/src/docs/content/console/models.mdx`):
  - Default rule: *"All our models are hosted in the US and EU. Our providers follow a zero-retention policy and do not use your data for model training, with the following exceptions:"*
  - `deepseek-v4.1-flash-free`: *"DeepSeek V4.1 Flash Free is free on OpenCode for a limited time. Its provider follows a zero-retention policy and does not use your data for model training."*
  - `hy4-flash-free`: *"Hy4 flash Free is free on OpenCode for a limited time. Its provider follows a zero-retention policy and does not use your data for model training."*
  - `mimo-v2.6-flash-free`: *"MiMo-V2.6-Flash Free is available on OpenCode for a limited time. The team is using this time to collect feedback."* (Not listed in Privacy exceptions.)
  - `jev-1.13-free`: *"Jev 1.13 Free is available on OpenCode for a limited time."* (Not listed in Privacy exceptions.)
  - `subq-savant-1.4-free`: *"Not used for model training, but requests are retained and may be reviewed by the provider to detect misuse."*
  - `tinsel-alpha-free`: *"Not used for model training. Data is retained for 30 days."*
  - `flint-40b-free`: *"During its free period, collected data may be used to improve the model. Data is retained for 30 days."*
  - `tidepool-alpha-free`, `seaglass-alpha-free`, `iceman-free`: *"During its free period, collected data is retained and used to improve the model."*
  - `Big Pickle`: *"During its free period, collected data may be used to improve the model."*
  - `nemotron-3.5-lightning-free` & `nemotron-3.5-super-vl-free`: *"Trial use only — do not submit personal or confidential data. Your use is logged for security purposes and to improve NVIDIA products and services."*
- **OpenCode Privacy Policy** (`https://opencode.ai/legal/privacy-policy`, effective Dec 1, 2026):
  - *"Prompts are passed through to the upstream model provider to provide the services and are not stored, except by hosted agents, which keep sessions until 30 days without activity and email records until the inbox is disconnected"*
- **OpenCode Terms of Service** (`https://opencode.ai/legal/terms-of-service`, effective Nov 25, 2026):
  - *"In addition, if you are using the Services through an unpaid account, we may use Content to further develop and improve our Services, except Content obtained or derived from a Connected Service (as defined in our Privacy Policy), which we never use for that purpose."*
  - *"If you use OpenCode with Third Party Models, then your Content will be subject to the data retention policies of the providers of such Third Party Models. Although we will not retain your Content, we cannot and do not control the retention practices of Third Party Model providers."*
- **GitHub Issue #64304** (`https://github.com/anomalyco/opencode/issues/64304`, 2026-11-16):
  - Open bug where *"Four Free models fail with HTTP 400 when 'Allow free endpoints that train on request data' is disabled"* despite docs stating zero retention and no training.

## Checked
- `https://opencode.ai/privacy` — 404 Not Found
- `https://opencode.ai/terms` — 404 Not Found
- `https://opencode.ai/docs/console/` — Console intro only; no model data-retention or training policy
- `https://opencode.ai/legal` — Legal index linking to Privacy Policy and Terms of Service above
