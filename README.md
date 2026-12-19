# capataz

> Formerly `empresa-orquestador` (renamed in 0.7.0). If you installed it under the old name, run `claude plugin marketplace remove empresa-orquestador` and install it again as shown below.

**English** · [Español](README.es.md)

A Claude Code plugin that turns Claude into a project manager and **OpenCode** into the workforce.

You give Claude a task. Claude does **not** do the work itself. It writes a self-contained prompt and an **executable acceptance script**, then launches the job in OpenCode, on NVIDIA models by default. Inside OpenCode, a `direccion` (management) agent splits the task across department heads and specialist agents. When the job ends, Claude runs the acceptance script **outside** OpenCode: only `ACEPTACION=OK` counts as done. If anything is wrong, Claude sends a correction prompt back and checks again.

```
you ──► Claude Code ──► prompt + acceptance script
                          │
                          ▼
                 OpenCode (NVIDIA by default)
                 direccion ─► department heads (D01–D25) ─► 322 specialist agents
                          │
                          ▼
           Claude runs the acceptance script ─► ACEPTACION=OK / correction loop
```

## Why use it

- **Cheap execution, careful review.** The heavy work runs on NVIDIA models, or any others you configure, through OpenCode; Claude only plans and verifies.
- **"Done" means tested.** A task is complete only when a script you can read and rerun exits 0.
- **Automatic backup** of every file a task will touch, before OpenCode starts.
- **Model fallback chain.** If a model is rate-limited (429) or down, the task moves to the next model automatically, which continues the same OpenCode session instead of starting over.
- **A ready-made agent company.** 322 agents in 25 departments (engineering, QA, security, legal, marketing, SEO, design…), plus review committees that debate and vote before risky changes.
- **No Claude context cost.** The agents ship as OpenCode payload; they are never loaded into Claude Code.
- **Lean OpenCode context.** `direccion` only sees department heads and committees, each head only sees its own branches, specialists cannot launch subagents, and reserve departments are not installed by default. Measured: a specialist call went from 39k to 22.7k context tokens.

## Requirements

- [Claude Code](https://claude.com/claude-code).
- [OpenCode](https://opencode.ai) **2** installed (`npm i -g @opencode/cli@latest`). OpenCode 1.x, the `opencode-ai` package, is not supported: it cannot read the permissions of these agents.
- A working model provider in OpenCode. By default, an **NVIDIA API key** (for example `NVIDIA_API_KEY`, or OpenCode's credential setup). No key is included. See [Other models](#other-models).
- **Windows** with PowerShell 5.1+, or **macOS / Linux** with PowerShell 7 (`pwsh`).

Without these the plugin refuses to run: a start-up check blocks the skill and the launcher exits.

## Install

1. Add the plugin to Claude Code:

   ```powershell
   claude plugin marketplace add andreumullor-lgtm/capataz
   claude plugin install capataz@capataz
   ```

2. Install the agents into OpenCode. **This changes your OpenCode configuration.** Existing agents with different content are backed up first. If you already have an `opencode.json`, it is backed up and only its `agents` block (model and permissions of the installed agents) is merged; everything else stays as it is. Try `-Simular` (dry run) first.

   ```powershell
   # Windows
   powershell -NoProfile -ExecutionPolicy Bypass -File scripts/instalar-agentes-opencode.ps1 -Simular
   # macOS / Linux
   pwsh -NoProfile -File scripts/instalar-agentes-opencode.ps1 -Simular
   ```

   Options: `-Destino <dir>` (OpenCode config folder; default `OPENCODE_CONFIG_DIR` or `~/.config/opencode`), `-SinCatalogo` (core agents only), `-ConReserva` (also install the 115 reserve-department agents), `-ConExtras` (also install the optional `extras` pack), `-Limpiar` (remove, with backup, this plugin's agents that are installed but not selected), `-Simular` (dry run).

   The installer stores the plugin version next to the agents. When an update changes the agents, the start-up check reminds you to reinstall them.

3. Start a Claude Code session and ask for a task. Claude uses the `orquestar-con-opencode` skill.

## Other models

To use other providers, create `capataz.json` in your OpenCode config folder (`~/.config/opencode`):

```json
{
  "modelos": ["anthropic/claude-sonnet-5-5", "openrouter/some/model"],
  "ligero": "anthropic/claude-haiku-5-5"
}
```

`modelos` is the chain, in order: the first one does the work and the next ones take over if it fails. Use the names that `opencode models` prints. `ligero` is optional and is only used with `-Ligera`. **Paid providers will charge you for every task.**

## What's inside

| Folder | Content |
| --- | --- |
| `opencode/agents/nucleo` | 29 core agents: `direccion`, 25 department heads, general committees. |
| `opencode/agents/catalogo` | 283 specialist agents (115 of them in reserve departments, listed in `reserva.txt`), mostly from [agency-agents](https://github.com/msitarzewski/agency-agents) (MIT). |
| `opencode/agents/extras` | 10 optional agents tied to Spain and to specific websites (GDPR/LSSI, Spanish electrical code, Spanish copywriting, site committees). Not installed by default. |
| `skills/` | `orquestar-con-opencode` (delegate tasks to OpenCode) and `generar-shorts` (method for producing vertical short videos with local voice, Remotion and automatic QA; the video scripts and models are not included). |
| `scripts/` | `oc-tarea.ps1` (launcher), `gate-opencode.ps1` (start-up check), `instalar-agentes-opencode.ps1`, `ver-tareas.ps1` (live log viewer), `oc-bucle.ps1` (long security-review loop). |
| `templates/` | Prompt and acceptance-script templates. |

The full department map is in [docs/estructura.md](docs/estructura.md).

## Language

The agents, the skill and the script messages are written in **Spanish**. The models work fine with tasks written in English, and Claude reads the Spanish instructions without problems. Translations of the core agents are welcome (see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Known limits

- Used with real models on Windows only. On macOS and Linux (PowerShell 7) the scripts pass the automated tests, which use a fake OpenCode; reports are welcome.
- If a command is running when a silent task is killed, it may finish in the background. Write idempotent tasks.
- The free NVIDIA tier can queue or rate-limit requests; availability is not guaranteed.

More detail (model chain, limits, flags) is in the [Spanish README](README.es.md).

## License

MIT. The agent catalogue derives largely from [msitarzewski/agency-agents](https://github.com/msitarzewski/agency-agents) (MIT). See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
