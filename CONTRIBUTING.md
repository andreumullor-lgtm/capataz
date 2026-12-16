# Contributing

Thanks for helping. Issues and pull requests are welcome in English or Spanish.

## Good first contributions

- **Test on macOS or Linux** (PowerShell 7) and report what breaks.
- **Translate core agents** in `plugins/empresa-orquestador/opencode/agents/nucleo` to English.
- **New agents** for the catalogue, or improvements to existing ones.
- **Other model providers** besides NVIDIA.

## Rules for agents

Each agent is a Markdown file with this exact frontmatter (LF line endings, no BOM):

```yaml
---
name: my-agent          # must match the file name
description: 'One line that says when to use it.'
mode: subagent          # only `direccion` is primary
---
```

## Before opening a pull request

Run the repository checks. They must end with `ACEPTACION=OK`:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools/aceptacion-plugin.ps1
```

Never commit API keys, personal paths or personal data. The check above scans for common secrets.

## License

By contributing you agree that your work is released under the MIT License.
