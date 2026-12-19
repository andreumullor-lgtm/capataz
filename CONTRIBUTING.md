# Contributing

Thanks for helping. Issues and pull requests are welcome in English or Spanish.

## Good first contributions

- **Test on macOS or Linux** (PowerShell 7) and report what breaks.
- **Translate core agents** in `plugins/capataz/opencode/agents/nucleo` to English.
- **New agents** for the catalogue, or improvements to existing ones.

## Rules for agents

Each agent is a Markdown file with this exact frontmatter (LF line endings, no BOM):

```yaml
---
name: my-agent          # must match the file name
description: 'One line that says when to use it.'
mode: subagent          # only `direccion` is primary
---
```

If you change an agent or its permissions, update `plugins/capataz/opencode/agents/version.json`. The repository check prints the new hash.

## Before opening a pull request

Run the repository checks. They must end with `ACEPTACION=OK` and `PRUEBA-SCRIPTS=OK`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/aceptacion-plugin.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File tools/prueba-scripts.ps1
```

Never commit API keys, personal paths or personal data. The first check scans for common secrets. The second one runs the scripts against a fake OpenCode: it needs Node.js, uses no models and takes about a minute. If you have OpenCode 2, also run `tools/prueba-opencode-real.ps1`: it uses your OpenCode with a fake provider and a temporary configuration.

## License

By contributing you agree that your work is released under the MIT License.
