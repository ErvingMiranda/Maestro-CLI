# Configuración

[← Índice](README.md)

Los valores por defecto de Maestro viven en `config/maestro.yaml`, dentro del clon y versionados. Lo que cambias desde `maestro config` o la GUI se guarda aparte, por usuario, en `%LOCALAPPDATA%\Maestro\config.yaml`: el clon queda limpio y `maestro update` no se bloquea. La preferencia de tema de la GUI está en `%LOCALAPPDATA%\Maestro\gui.json`.

## Ver y editar

```powershell
maestro config show   # configuración efectiva y origen de cada valor; no edita
maestro config        # editor en la terminal
```

```text
Configuracion efectiva

repository       C:\...\mi-repo
driver           codex
reasoning        medium
subagents        enabled
reviewer         codex

Origen

repository       autodetected
driver           config/maestro.yaml
reasoning        config/maestro.yaml
```

En el editor, ↑↓ mueven, ←→ cambian el valor, Enter acepta y Esc sale sin guardar. Edita `driver.default`, `review.driver`, `reasoning.default`, `subagents.enabled`, `subagents.preferred` y `subagents.max_parallel`. La GUI usa el mismo editor de YAML. Escribe tus preferencias solo al elegir Guardar, conserva comentarios y campos ajenos, y valida antes de reemplazar el archivo. Sin terminal interactiva equivale a `config show`. En **Origen**, `preferencias de usuario` indica un valor que guardaste tú.

Maestro no migra cambios que hayas hecho antes a mano en `config/maestro.yaml`: se siguen leyendo como valores por defecto de ese clon. Para borrar tus preferencias, elimina `%LOCALAPPDATA%\Maestro\config.yaml`. Dejar vacío un campo en el editor quita tu valor y vuelve al de `config/maestro.yaml`.

## Precedencia

```text
defaults internos  →  config/maestro.yaml  →  %LOCALAPPDATA%\Maestro\config.yaml  →  argumentos de la CLI
```

Los argumentos siempre ganan. Si el YAML dice `driver.default: codex`, `maestro run "..."` usa Codex; `maestro run --driver claude "..."` usa Claude solo en esa ejecución.

El repositorio se obtiene así:

1. `--repo` o `-Repo`, si lo pasas.
2. Si `repository.autodetect` es `true`, `git rev-parse --show-toplevel` desde el directorio actual.
3. Si no hay repositorio, Maestro se detiene, explica `--repo` y sale con código 2.

```powershell
cd C:\ruta\mi-repo
maestro run "Inspecciona el actualizador"

maestro run --repo "C:\ruta\mi-repo" "Inspecciona el actualizador"
maestro run --driver claude "Inspecciona el actualizador"
```

## Formato y campos

`config/maestro.yaml` admite mapas y escalares: comentarios, sangría de dos espacios, `true`/`false`, números y texto. No admite listas, anclas ni bloques multilínea, y no necesita un módulo de YAML.

Cambian la ejecución: `driver.default`, `review.driver`, `repository.autodetect`, los alias `claude.*`, `openai.default_model`, `routing.preferred_cross_family_review`, `reasoning.default`, `subagents.enabled`, `subagents.max_parallel`, `runtime.path` e `implement.test_command`. `preferred_family` no se envía a la CLI.

Se leen y se muestran, pero todavía no cambian el comportamiento: `reasoning.adaptive`, `reasoning.max` y `routing.max_review_rounds`.

## Modelos

**Claude.** Si no pasas `--model`, los alias salen de `config/maestro.yaml`: `lead` y `review` → `opus`, `implement` → `sonnet`, `explore` → `haiku`. `--model` los pisa.

**Codex.** No recibe `-m` si `openai.default_model` es `auto` y no pasas `--model`. Si la salida trae una línea `model: <slug>`, queda en `resolved_model`.

## Esfuerzo

`reasoning.default`, o `--reasoning low|medium|high|xhigh` en `run`, `review` y `dry-run`, llega a Codex como `-c model_reasoning_effort="<nivel>"`. Si el modelo elegido no admite `xhigh`, lo decide Codex. Claude no recibe esfuerzo: `run.yaml` registra `reasoning: 'not_applied'`.

## Subagentes

Maestro coordina investigaciones independientes de solo lectura y entrega sus resultados al agente principal, que escribe y produce una única conclusión.

- `subagents.enabled` habilita la evaluación de tareas compuestas. Las tareas pequeñas no pagan esa fase, y el planner puede decidir que una tarea debe ser secuencial.
- `subagents.max_parallel` limita los workers simultáneos.
- `subagents.preferred` elige driver, alias de Claude o modelo/familia de Codex verificado en su catálogo local reciente. Una preferencia no verificable se registra y se usa el modelo configurado; no se inventa un modelo.

Cada run guarda `subagents.json`, solicitudes, respuestas, estados y errores; las reviews guardan su análisis en `reviews/<review-id>/`. La delegación nativa adicional está desactivada para respetar el límite. Un fallo de planificación degrada al agente principal, y una mutación del repo bloquea su ejecución. Contrato y límites en [Uso diario: subagentes](daily-workflows.md#subagentes).

## Runtime

Por defecto el estado vive en `%LOCALAPPDATA%\Maestro\state`. `MAESTRO_RUNTIME_PATH` o `runtime.path` en `config/maestro.yaml` lo cambian; debe ser una ruta absoluta. Las protecciones de esa ruta están en [Seguridad](security.md#aislamiento-del-runtime) y su contenido en [Comandos](commands.md#dónde-quedan-los-runs).
