> **GSD-HYB — image plans run on the artist.** Before delegating each plan, read its
> frontmatter. A plan with `agent: artist` goes to the native subagent `gsd-hyb-artist` (Gemini
> `{{artist.model}}`, the only agent that can generate images) instead of `gsd-executor`: same
> invocation prompt, same banner, with the line `▶ gsd-hyb-artist → Gemini [{{artist.model}}]` as
> the caption of the `invoke_subagent` call. Route its result exactly as an executor's
> (`checkpoint` stops for the user: show the asset paths it lists). Every other plan follows the
> rules below unchanged.
