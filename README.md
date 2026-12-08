# Maestro

**Maestro es una caja de herramientas local para Windows que abre documentos, explora los resultados de Claude Code y Codex CLI y te lleva a Orca para orquestar agentes.**

![Maestro abre documentos, explora resultados y diagnostica el entorno. maestro orchestrate abre Orca, la ruta principal para orquestar; el núcleo nativo queda como respaldo.](docs/assets/maestro-overview.svg)

## Pruébalo

Necesitas Windows con **Windows PowerShell 5.1** y Git. Para lanzar tareas, además, Codex CLI o Claude Code con tu sesión iniciada. Orca es opcional. Maestro funciona sin claves propias. [Credenciales y aislamiento](docs/security.md#credenciales-en-la-edición-pública).

```powershell
# 1. Desde la carpeta de Maestro: añade la función maestro a tu perfil de PowerShell
powershell -NoProfile -File .\scripts\install-maestro.ps1

# 2. Abre una terminal nueva y comprueba el entorno
maestro doctor

# 3. Úsalo
maestro gui                          # caja de herramientas gráfica
maestro view .\docs\README.md        # abre un documento con el visor de Maestro
maestro orchestrate                  # abre Orca en el repositorio Git actual
```

El instalador no toca el PATH del sistema. Para quitarlo: `powershell -NoProfile -File .\scripts\uninstall-maestro.ps1`. Sin instalar, el mismo programa se llama con `.\scripts\maestro.ps1`.

## Orca primero, nativo de respaldo

`maestro orchestrate` abre Orca con su CLI oficial, registra el repositorio si hace falta y selecciona el checkout. Las tareas se inician desde Orca. Si Orca falta o falla, Maestro lo explica y ofrece `maestro orchestrate --native`, que abre el espacio de trabajo nativo en la terminal.

El núcleo nativo sigue disponible para tareas sueltas: `lead`, `explore` y `review` son de solo lectura, e `implement` escribe solo en un worktree aislado. Maestro nunca hace commit, push ni merge por ti.

## Qué puedes hacer

| Quiero… | Comando |
| --- | --- |
| Abrir la caja de herramientas | `maestro gui` (o `maestro` sin argumentos) |
| Ver Markdown, LaTeX o PDF | `maestro view <archivo>` |
| Orquestar agentes | `maestro orchestrate [--repo <ruta>]` |
| Lanzar una tarea nativa | `maestro run "<tarea>"` |
| Ver resultado, cambios o revisión | `maestro view <run-id>` · `maestro diff <run-id>` · `maestro review <run-id>` |
| Revisar cuota y entorno | `maestro limits` · `maestro doctor` |
| Configurar o actualizar | `maestro config` · `maestro update --check` |

Cada comando tiene su ayuda: `maestro <comando> --help`.

## Documentación

Empieza por el **[índice de la documentación](docs/README.md)**. Ahí están la instalación y las actualizaciones, todos los comandos, la configuración, la seguridad de `implement` y las herramientas documentales.

## Licencia

[MIT](LICENSE) para el código y la documentación de Maestro. Consulta los [avisos de terceros](THIRD_PARTY_NOTICES.md).
