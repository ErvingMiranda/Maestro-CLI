<h1><img src="docs/assets/maestro-hero.svg" width="840" alt="Maestro"></h1>

Maestro es una caja de herramientas para Windows. Puedes abrir documentos, consultar tareas de Moodle y trabajar con Codex CLI, Claude Code u Orca desde una misma aplicación.

## Pruébalo sin instalar

Desde la carpeta del proyecto, con Windows PowerShell 5.1 y Git disponibles:

```powershell
powershell.exe -NoProfile -STA -File .\scripts\maestro.ps1 gui
powershell.exe -NoProfile -File .\scripts\maestro.ps1 academia --demo
```

En la ventana, abre **Academia** y elige **Ver demo**. La demo funciona con cursos y tareas ficticios y no necesita una cuenta. Para usar tu Moodle, abre **Conectar Moodle** e indica la dirección HTTPS oficial. [Guía de Academia](docs/academia.md).

## Qué puedes hacer

| Quiero… | Comando con Maestro instalado |
| --- | --- |
| Abrir la aplicación | `maestro gui` |
| Ver la agenda de ejemplo | `maestro academia --demo` |
| Abrir Markdown, LaTeX o PDF desde la terminal | `maestro view <archivo>` |
| Abrir Orca en un repositorio | `maestro orchestrate` |
| Ejecutar una tarea con el agente configurado | `maestro run "<tarea>"` |
| Consultar resultados y cambios | `maestro view <run-id>` · `maestro diff <run-id>` |
| Revisar el entorno o consultar la cuota | `maestro doctor` · `maestro limits` |
| Consultar actualizaciones | `maestro update --check` |

En el visor de la aplicación también puedes abrir HTML local y previsualizar LaTeX. Para ejecutar una tarea de IA necesitas el CLI correspondiente y su sesión iniciada. Puedes abrir la interfaz de terminal con `maestro tui`. Usa `maestro <comando> --help` para ver las opciones.

- [Instalación y actualizaciones](docs/install.md)
- [Guías y referencia de comandos](docs/README.md)
- [Cambios](CHANGELOG.md)

## Créditos y licencia

Gracias a Roberto (robertofabiot) por [moodle-mcp](https://github.com/robertofabiot/moodle-mcp), referencia para la integración de Academia. Maestro consulta las APIs de Moodle directamente desde PowerShell y .NET. Puedes usar Academia sin instalar ni ejecutar el servidor MCP.

El código, la documentación y la marca de Maestro se distribuyen bajo la [licencia MIT](LICENSE). Consulta los [avisos de terceros](THIRD_PARTY_NOTICES.md) para los componentes incluidos.
