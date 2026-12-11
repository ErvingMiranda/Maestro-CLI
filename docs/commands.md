# Comandos y runs

[← Índice](README.md)

Todas las interfaces (GUI, TUI y CLI) llaman al mismo entrypoint, `scripts/maestro.ps1`, y comparten artefactos. La arquitectura está en [Uso diario y arquitectura](daily-workflows.md).

## Orquestar con Orca

```powershell
maestro orchestrate
maestro orchestrate --repo "C:\Mis proyectos\Mi repo"
maestro orchestrate --native
```

`maestro orchestrate` abre Orca mediante su CLI oficial de Windows, selecciona el checkout Git actual (o el de `--repo`) y registra el repositorio si hace falta. Solo prepara la interfaz: las tareas y los agentes se inician desde Orca. Detalles del CLI de Orca en su [referencia oficial](https://orca.dev/docs/cli/reference).

Si Orca falta o falla, Maestro muestra el error y la opción `--native`, que abre la TUI. Orca es una dependencia opcional: el resto de comandos funciona sin él.

## GUI y TUI

`maestro gui [--repo <ruta>]` abre la caja de herramientas de Windows (WPF, STA). Desde Inicio puedes abrir documentos en el visor, consultar el último resultado y abrir Orca con el repositorio elegido. Academia tiene su propia sección. También da acceso a runs, respuestas, cambios, límites, diagnóstico, configuración, tema claro/oscuro, actualizaciones y, como respaldo, a la tarea nativa. `maestro` sin argumentos la abre desde una terminal interactiva.

`maestro tui` (alias `menu`; `--repo` elige el repositorio inicial) es el espacio de trabajo en la terminal, con cuatro pantallas:

| Pantalla | Contenido |
| --- | --- |
| **Panel** | Repositorio, rama y estado, agentes instalados, trabajo en curso, ejecuciones filtrables y su detalle con revisión y subagentes |
| **Nueva tarea** | Repositorio, agente, rol, esfuerzo, tarea multilínea, adjuntos y capturas, y el comando CLI equivalente |
| **Actividad** | Salida en vivo, etapas y subagentes del comando en curso |
| **Herramientas** | Límites, doctor, probe, actualizaciones, documentos y configuración |

`1`–`4` cambian de pantalla, `Ctrl+E` ejecuta, `Ctrl+P` lanza una vista previa, `Ctrl+X` detiene y `?` muestra todos los atajos. Respuestas, revisiones y diffs se leen dentro de la terminal. Sin terminal interactiva (salida redirigida o CI) no lee teclas: lista los comandos y sale. `NO_COLOR` quita los colores y `MAESTRO_TUI_ASCII=1` usa bordes ASCII para fuentes sin dibujo de cajas.

## Academia

`maestro academia --demo` muestra la agenda ficticia. Para consultar una cuenta, conecta Moodle y guarda la sesión desde la GUI. `maestro academia --help` lista los comandos para pendientes, asistencia y la agenda clásica. [Guía de Academia](academia.md).

## Tareas nativas

Dentro de un repositorio Git:

```powershell
maestro run "Inspecciona el actualizador"
maestro run --role implement "Anade la validacion"
maestro diff <run-id>
maestro view <run-id>
maestro review <run-id>
maestro view <run-id> --review
```

Roles: `lead` (por defecto), `implement`, `explore` y `review`. Solo `implement` escribe, y únicamente en un worktree propio; ver [Seguridad](security.md#implement-en-un-worktree). En `review` el rol del revisor es siempre `review`.

`run` exige un repositorio Git. Si el working tree no está limpio, se detiene; `--allow-dirty` permite inspeccionarlo, sin dar permiso de escritura. `--dry-run` crea los artefactos y no lanza el agente. El prompt va por stdin. Al terminar, Maestro muestra el id, el modelo y los comandos para ver, abrir o revisar el resultado.

`--verbose` en `run` y `review` muestra la ruta, el comando, el código de salida y la duración exacta. Sin ese flag, Maestro dice qué pasó y qué puedes hacer ahora, sin volcar `RUN`, `DIR` ni `STATUS`.

`prepare` crea `<runtime>\<fecha>-<repo>\handoff.md` con rama, HEAD y `git status`, sin lanzar un agente; sin tarea, el objetivo queda como `(completar)`. `dry-run` imprime el comando de lectura sin crear un run; el repositorio sale de `--repo`, si no del context pack, si no de la autodetección.

La forma larga anterior sigue valiendo:

```powershell
.\scripts\maestro.ps1 run -Repo "C:\ruta\repo" -Driver codex -Role lead -Task "Disenar una funcionalidad"
```

### Adjuntos

`run --image captura.png --attach informe.txt` acepta archivos repetibles, y `--clipboard` captura la imagen del portapapeles de Windows. GUI y TUI permiten adjuntar varias capturas sin perder la tarea.

- Las copias y `attachments.json` quedan dentro del run, con origen y hash, fuera del repo, del worktree y de `changes.patch`.
- Texto UTF-8 de hasta 256 KiB entra como evidencia al prompt; otros archivos se conservan. Máximo 20 MiB por archivo.
- Las imágenes se envían solo si la ayuda del driver confirma transporte local. Codex admite `--image`; Claude conserva la evidencia y recibe un aviso explícito porque su transporte local de imágenes no está verificado. `review` reutiliza los adjuntos.
- Un portapapeles vacío u ocupado degrada sin borrar la tarea. `run.yaml` registra `attachments_count` y `visual_transport`.

## Ver, abrir y revisar

```powershell
maestro view "C:\Mis documentos\Notas.md"
maestro open <run-id> --select response
maestro open <run-id> --select review
```

`view <run-id>` muestra `response.md` y `view <run-id> --review` la revisión completa. Un archivo existente tiene prioridad sobre un run-id: Markdown abre una preview HTML local en el navegador, LaTeX compila hacia una preview PDF y PDF usa el visor predeterminado. Al redirigir la salida de un run se conserva el texto UTF-8. Arquitectura, seguridad y límites del lector en [Herramientas documentales](document-tools.md).

`open` abre la carpeta del run; `--select response` o `--select review` deja ese archivo seleccionado para arrastrarlo.

`review` localiza el run (o uno antiguo en `runtime/`), lee el context pack y lanza al revisor en solo lectura. El repositorio es el del run, no el directorio actual. `--driver` elige el revisor de esa ejecución y pisa `review.driver`; `--dry-run` también vale. Si ya hay una review que no sea `dry_run`, no la sobrescribe. Claude sigue en `--permission-mode plan`; si esa ejecución cita un plan nuevo, Maestro copia ese texto a `review-response.md`, sin elegir el archivo más reciente de la carpeta de planes. Si también existe `review-full.md`, `view --review` y `open --select review` usan ese archivo: es la revisión larga cuando el comando solo devolvió un resumen.

## Límites de uso

`maestro limits` (alias `usage`) muestra el uso restante y los reinicios de Codex mediante `codex app-server --stdio` (`account/rateLimits/read`). No requiere repo ni crea runs. Para Claude Code, Maestro puede mostrar el resumen local de su línea de estado si la configuras con `scripts/Maestro.Limits.ClaudeStatusLine.ps1`. Si no hay un resumen vigente, consulta `/usage` desde Claude Code. `--verbose` muestra mecanismo y error, sin credenciales.

## Dónde quedan los runs

El estado vive fuera de la instalación y del repo objetivo: por defecto `%LOCALAPPDATA%\Maestro\state`. Cómo cambiarlo y qué protecciones tiene: [Configuración](configuration.md#runtime) y [Seguridad](security.md#aislamiento-del-runtime).

```text
%LOCALAPPDATA%\Maestro\state\
  <fecha>-<repo>-<run-id>\
    handoff.md  request.md  response.md  run.yaml
    stdout.log  stderr.log
    attachments.json  attachments\clipboard-01.png
    review-request.md  review-response.md  review-full.md  review.yaml
    review-stdout.log  review-stderr.log
  wt\<run-id>\
  drafts\<id>\
  cache\codex-probe.json
  probes\<id>\
```

Un run `implement` también guarda `before-*.txt`, `after-*.txt`, `changes.patch`, `changes-stat.txt` y, si había comando de pruebas, `test-stdout.log` y `test-stderr.log`. Los runs antiguos en `runtime/` se siguen encontrando para `view`, `open`, `diff` y `review`; no se migran.

**Estados.** `completed`, `failed`, `failed_infrastructure`, `invariant_violation`, `tests_failed`, `tests_timeout`, `interrupted`, `dry_run` y `blocked_by_usage_limit`.

- `blocked_by_usage_limit`: el agente alcanzó un límite de uso del servicio. No es un fallo de Maestro y no se reintenta. La cuota se detecta con exit distinto de 0; una mención de "quota" con exit 0 sigue siendo `completed`.
- `failed_infrastructure`: reconoce `helper_unknown_error: setup refresh had errors`, `Failed to create unified exec process` y `windows sandbox failed` incluso con exit 0, devuelve código 1 y conserva logs.
- El orden de detección es cuota real, infraestructura, error de proceso o repo cambiado, y finalmente `completed`. Se usa la salida original y la respuesta, antes de que la presentación pueda ocultar el error.

**Context pack.** `prompts/handoff.md` es el contrato. `prompts/run.md` es el prompt de solo lectura y `prompts/implement.md` el de `implement`. `prompts/reviewer.md` y `prompts/reviewer-implement.md` son las instrucciones del revisor. El pack generado vive en el runtime y no se versiona.

## Alcance de esta versión

La GUI requiere Windows con WPF y STA. Maestro no hace merges ni borra un worktree con trabajo del agente. No elige el razonamiento automáticamente, no envía imágenes locales a Claude, no lee configuración de usuario fuera del clon, no se actualiza en silencio al arrancar y no ejecuta rondas de revisión por sí solo.
