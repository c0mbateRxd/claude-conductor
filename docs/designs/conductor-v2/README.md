# Conductor v2: design record

This is the full record of the v2 design brainstorm (2026-12-06), kept for future reference. The design was reviewed in four rounds of independent "Goldfish" reviews ([Elephant-Goldfish Model](https://github.com/google/elephant-goldfish-model) style). Each reviewer was a free worker agent with no memory of the earlier discussion.

## Start here

| File | What it is |
|---|---|
| [concepts_brief.md](concepts_brief.md) | The main document: analysis, then the resolutions from every review round (A, R, T, U items), goals, alternatives, and the build order. **Later rounds override earlier ones: U > T > R > A.** |
| [decisions.md](decisions.md) | The decision log from the clarification phase (D1–D15) and the hard constraints. |
| [findings.md](findings.md) | Merged research: OpenRouter data sources, benchmark table, the ECC pipeline cut down, risks. |
| [analysis.md](analysis.md) | First critique of conductor v1 and what ECC and icm-architect offer. |

## Research (`research/`)

Reports from worker agents that read the source material:
- ECC (`web-ecc-*`)
- icm-architect (`web-icm`)
- OpenRouter's model and benchmark data (`web-openrouter`)
- Anthropic's guidance on folders and files as context (`web-anthropic-fs`)
- OpenAI's mcpfs (`web-openai-mcpfs`)
- OpenCode Zen's data policy (`web-zen-policy`)

These are unverified summaries by free models. Check the cited URLs before relying on a detail.

## Reviews (`reviews/round-N/`)

One file per review lens:
- design
- readiness
- structural
- codebase
- zoom-out
- comprehension
- inventive

Round 3 used three of the lenses. Line numbers in the reviews refer to the brief as it was at that round, and to the v1 code at commit `43fc096`. The `review/skill/` paths they cite are the v1 copy.

## Status

Brainstorm finished after round 4. Next steps:
- formal design document: `docs/designs/conductor-v2.md`;
- implementation in the order given in U10.
