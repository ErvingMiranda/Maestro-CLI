# Uso diario y arquitectura

Maestro conserva Windows PowerShell 5.1. La GUI usa [WPF de .NET](https://learn.microsoft.com/en-us/dotnet/desktop/wpf/overview/), ya disponible en Windows; no incorpora Electron, WebView, servidor, npm ni otro runtime. WPF proporciona controles nativos, foco y navegación por teclado. La TUI sigue siendo útil en una terminal y la CLI permite scripts.

## Un núcleo, tres adaptadores

`scripts/maestro.ps1` conserva la única versión y captura errores/códigos. Carga `Maestro.Core.ps1` (funciones sin ejecutar tareas) y `Maestro.Commands.ps1` (despacho). El core carga los módulos existentes de configuración, drivers, runtime, documentos, implement, límites y actualizaciones. Los adaptadores no reconstruyen estos flujos.

La CLI despacha argumentos. GUI y TUI llaman ese entrypoint con el mismo adaptador (`Maestro.Menu.ps1`): un proceso PowerShell STA oculto, con argumentos literales, stdout y stderr drenados simultáneamente. La ventana permanece activa, muestra el estado y conserva tarea/adjuntos tras errores. Solo permite un comando en curso: muestra su salida en vivo y el tiempo transcurrido, y **Detener** termina el árbol de procesos del comando tras confirmarlo. Un run detenido puede quedar con estado `running`; el repositorio original no se toca. Para cerrar la ventana hay que esperar el resultado o detener el comando.

GUI y TUI consultan `Get-MaestroRunSummaries`: incluye runtime externo y runs históricos sin moverlos. Los targets usan la carpeta completa cuando hay identificadores ambiguos. Guardar configuración usa `Set-MaestroConfigValues`, el único editor del YAML: un valor vacío borra la clave, una sección inexistente se crea, las cabeceras con comentario se respetan y el resultado se valida con el mismo cargador antes de reemplazar el archivo. GUI y TUI no validan por su cuenta. No se toca la configuración global de Codex/Claude.

## GUI y TUI

```powershell
maestro gui --repo "C:\ruta\repo"
maestro tui
maestro config show
```

La GUI es la caja de herramientas para consultar runs, respuestas, revisiones y cambios, usar el visor de documentos y acceder a configuración, diagnóstico, límites y actualizaciones. Las acciones nativas de tarea y revisión siguen disponibles. Actualizar requiere primero consultar y después la acción explícita Instalar.

La TUI es un espacio de trabajo de pantalla completa: Panel, Nueva tarea, Actividad y Herramientas, con un lector interno para respuestas, revisiones y diffs. Mientras un comando corre se puede seguir navegando; la cabecera y el pie muestran su progreso. Igual que la GUI, admite un comando a la vez, `Ctrl+X` detiene el árbol de procesos tras confirmarlo y salir con un comando en curso pide confirmación y lo detiene. Las etapas salen de lo que el core imprime y los subagentes se leen de `subagents.json` o, mientras corren, de las carpetas que ya existen en el run: la TUI observa, no cambia la coordinación. `Read-Utf8` lee en modo compartido, así que observar `run.yaml` o `subagents.json` mientras el core los reescribe nunca bloquea al run. Con stdio redirigido no intenta leer teclas y muestra los comandos equivalentes. `maestro` sin argumentos abre GUI en terminal interactiva; en ejecución redirigida conserva `check`.

## Entrada de orquestación

`maestro orchestrate [--repo ruta]` usa el checkout Git que contiene la carpeta indicada o el directorio actual. `maestro orchestrate --native [--repo ruta]` usa la misma entrada que `maestro tui`. En una consola con salida redirigida, la TUI muestra los comandos equivalentes.

El adaptador de Windows busca el ejecutable nativo de Orca en `ORCA_CLI_COMMAND`, en `PATH` o en la instalación por usuario. Si una sesión declara `ORCA_CLI_COMMAND`, esa elección es la que se usa. Envía las operaciones al entorno `local`, invoca `orca open` y busca el checkout con `worktree show`. Si Orca desconoce el repositorio, `repo add` registra su checkout principal. La selección apunta al checkout solicitado con `worktree activate`, incluso desde un worktree vinculado. Si Orca oculta un worktree externo, la selección puede requerir mostrarlo desde Orca. [Referencia oficial del CLI](https://orca.dev/docs/cli/reference), [guía oficial de comandos](https://github.com/stablyai/orca/blob/main/skill-guides/orca-cli.md), [visibilidad de worktrees](https://orca.dev/docs/model/worktrees).

La ruta del checkout viaja como un único argumento. El proceso de Orca recibe variables de rutas de Windows y una entrada estándar vacía. La CLI entrega mensajes de error propios y código `1` si falla Orca. El usuario decide cuándo abrir la TUI con `--native` y cuándo iniciar una tarea.

## Cómo está hecha la TUI

- `Maestro.Tui.cs` (compilado con `Add-Type`, como el visor Markdown) mantiene un lienzo de celdas y vuelca solo las filas que cambian, en una escritura por cuadro y con salida sincronizada: no hay parpadeo ni `Clear-Host`. También activa las secuencias VT y devuelve el modo previo para restaurarlo.
- `Maestro.Tui.ps1` es el motor: tema, teclado normalizado (AltGr escribe texto, `Ctrl+…`/`Alt+…` son atajos), editor de texto, listas, ciclo de vida de la consola y bucle principal. La TUI usa la pantalla alternativa y sin ajuste automático de línea; al salir, incluso tras un error, restaura cursor, modo de consola, code page y `Ctrl+C`.
- `Maestro.TuiApp.ps1` contiene estado, datos, acciones y teclas; `Maestro.TuiViews.ps1`, el render. El estado no hace E/S de consola, de modo que las pruebas lo recorren con teclas simuladas.
- Se descartaron Terminal.Gui y Spectre.Console: añaden DLL y un modelo de eventos ajeno a PowerShell 5.1 sin resolver nada que el lienzo propio no cubra. Requisito: Windows 10 o posterior sin consola heredada; Windows Terminal ofrece el mejor resultado.

## Subagentes

`enabled`, `preferred` y `max_parallel` se aplican desde el YAML. Se considera planificación si el objetivo tiene al menos 240 caracteres, o al menos 80 y dos separadores de frases/listas. Este filtro evita llamadas extra en tareas pequeñas; el planner aún debe declarar dos o más investigaciones independientes con rutas concretas. Tareas secuenciales se resuelven con el principal. El planner admite hasta ocho trabajos; el pool jamás supera `max_parallel` simultáneos.

Cada worker inspecciona en solo lectura. Codex usa sandbox read-only, aprobaciones never y configuración global ignorada. Claude usa restricted, dontAsk, MCP estricto y únicamente Read/Glob/Grep; no recibe Bash, Write, Edit ni Agent. Las capacidades se comprueban contra la ayuda del CLI instalado. El principal es el único escritor, y en implement trabaja en el worktree administrado después del preflight habitual. Ambos drivers reciben instrucciones de no iniciar delegación nativa adicional.

`preferred: codex` o `claude` elige familia del worker. Los alias Claude se validan según el contrato del driver. Codex acepta un slug presente en `models_cache.json` reciente; familias como `luna` se resuelven solo si hay un modelo ofrecido en ese catálogo. Si no puede verificarse, queda evidencia de la preferencia y del fallback al modelo configurado. No se modifica el catálogo ni se inventan modelos.

`subagents.json` registra el planner, selección, límite, cada objetivo/scope/driver/modelo/estado y ruta de resultado. Los artefactos individuales están en `subagents/`. El principal recibe cada resultado dentro de un bloque `<subagent-data>`, marcado como evidencia no confiable y recortado a 20 000 caracteres (el texto completo queda en `subagents/`). Plan inválido o fallo de workers no se reintenta: se registra la degradación (`partial`, o `failed` si ningún worker terminó; en ese caso el principal trabaja sin evidencia de subagentes). Una mutación detectada durante análisis bloquea al principal. Cada review tiene su propio directorio `reviews/<id>/`.

Para acotar el coste de verificar el aislamiento, más de 5000 archivos o 250 MiB de contenido cancela la fase de subagentes antes de llamar modelos y registra el motivo; el principal continúa. Se incluye contenido ignorado en la comprobación. Para un run histórico fuera del runtime actual, el nuevo análisis de review se guarda en el runtime actual y `review.yaml` enlaza su manifest absoluto.

## Adjuntos y reasoning

```powershell
maestro run --image "C:\capturas\error.png" --attach "C:\evidencia\notas.txt" "Analiza el error"
maestro run --clipboard --reasoning xhigh "Analiza esta captura"
```

GUI/TUI guardan las capturas al pegarlas, sin depender de lo que contenga el clipboard al ejecutar después. Los archivos se copian al run externo y se conservan incluso si el agente falla. Las rutas relativas se resuelven desde la ubicación actual de PowerShell. Se rechazan junctions, enlaces simbólicos y archivos mayores de 20 MiB; las carpetas sincronizadas por OneDrive se aceptan. `attachments.json` registra origen, tipo y hash. Texto UTF-8 pequeño entra al contexto; los binarios quedan como evidencia. Las imágenes se mandan al driver solo si su interfaz instalada ofrece transporte local. Claude degrada explícitamente: conserva archivos, no afirma haber visto imágenes. Las reviews reutilizan la evidencia.

Precedencia: default interno → `reasoning.default` → `--reasoning`. Codex recibe `model_reasoning_effort` para low/medium/high/xhigh; `run.yaml` guarda el nivel aplicado. El soporte de un nivel por el modelo sigue correspondiendo a Codex. Claude registra not_applied.

## Límites y aislamiento

Codex consulta su estado usando el mecanismo existente. Claude no se invoca con `-p /usage`: los comandos integrados de su interfaz interactiva no están disponibles en print mode ([documentación oficial](https://code.claude.com/docs/en/headless)). Maestro muestra que esa consulta no está disponible y orienta a abrir Claude y usar `/usage`; no lee credenciales ni consume una tarea para intentar obtenerlo.

Implement conserva runtime externo, worktree aislado, bloqueo de ramas protegidas, invariantes de Git, exportación del patch y preflight fail-closed. Si el probe es ambiguo o demuestra una fuga, no se habilita escritura. Esta iteración no publica versiones ni modifica develop/main.

## Validación

Las suites existentes cubren CLI, implement, update, documentos y límites. Las nuevas cubren core cargable, argv literal, precedence, archivos/clipboard simulado, planner/workers/artefactos, pool real de procesos y controles/eventos WPF. Los tests de GUI renderizan el XAML a bitmap y ejecutan comandos stub por el entrypoint; no prueban drivers facturables ni sustituyen una comprobación física de teclado, lector de pantalla o portapapeles humano. Los smoke tests con drivers reales se registran por separado.
