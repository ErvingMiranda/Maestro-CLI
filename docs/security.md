# Seguridad y aislamiento

[← Índice](README.md)

## Política

- Un driver por tarea. El revisor es de la otra familia, salvo que pidas lo mismo a propósito o la configuración apague `routing.preferred_cross_family_review`. En un run `implement`, si no pasas `--driver`, revisa la otra familia: Codex implementa y Claude revisa, o al revés.
- El máximo de rondas está en el YAML; el script no las ejecuta solo.
- `lead`, `explore` y `review` son de solo lectura. `implement` escribe solo en su worktree.
- Maestro no hace commit, push, merge, tag ni release. Tú decides eso después.

## Credenciales en la edición pública

Maestro 0.8.0 funciona sin claves o tokens propios. El visor, la configuración y la ayuda son locales. `run` y `review` usan la sesión de Codex CLI o Claude Code cuando ejecutan una tarea. `limits` consulta la cuota de la sesión de Codex y remite a `/usage` en Claude Code. `orchestrate` usa Orca local y le pasa una lista de variables de sistema. `update` usa Git y la autenticación que Git tenga configurada si el remoto la requiere. La automatización de releases de GitHub usa el token que Actions genera para su ejecución.

La integración experimental con Academia queda fuera de esta edición. Arranca Maestro desde una sesión sin claves personales de integraciones. Los procesos nativos pueden heredar el entorno de esa sesión.

Si se incorpora una integración que requiera un secreto, su proceso dedicado lo recibirá al arrancar mediante una variable de entorno de proceso. El adaptador leerá el valor al inicio y lo retirará del entorno antes de iniciar otros procesos. Cada hijo recibirá una lista explícita de variables y solo el proceso autorizado recibirá el secreto cuando lo necesite. El valor quedará fuera de los argumentos, archivos de configuración, estado del runtime, prompts y logs. Las pruebas usarán valores ficticios para verificar la ausencia del secreto en esos destinos y en el entorno de procesos ajenos a la integración.

## Implement en un worktree

```powershell
maestro run --role implement "Anade la validacion"
maestro diff <run-id>
maestro diff <run-id> --stat
maestro review <run-id>
```

El checkout donde trabajas no es el workspace del agente. Maestro crea un worktree para ese run:

```text
repo original
    develop (commit)
        git worktree add
            <runtime>\wt\<run-id>
                agente con escritura
```

- **Base.** La rama local `develop`, sin fetch. Si no existe, el run se detiene. El working tree original puede estar sucio: Maestro avisa y no mete esos cambios en el worktree, porque la base es un commit.
- **Rama.** `maestro/<slug>-<id8>`; el slug sale de la tarea, en ASCII, sin prefijo `feat`, `fix` ni `chore`.
- **Rechazos.** Si el repo tiene `.gitmodules`, si la rama destino ya existe, si el nombre no pasa `git check-ref-format`, o si el destino sería `main`, `master`, `develop` o `release/*`. Maestro no ejecuta `reset`, `clean` ni `checkout` sobre el checkout original.

**Evidencia.** Antes del agente guarda `before-status.txt`, `before-refs.txt` y `before-gitmeta.txt`; después, los `after-*`, `changes.patch` y `changes-stat.txt`. El patch incluye modificaciones, archivos nuevos, borrados, renombres y binarios. `git diff` no basta porque no ve lo que no está en el índice: Maestro usa un índice temporal y no toca el real.

**Invariantes.** Si HEAD, la rama, alguna ref, los hooks o la config local de Git cambian, el estado es `invariant_violation` y Maestro no intenta arreglarlo con `reset` ni `clean`. Si el agente falla, hay cuota, las pruebas fallan, hay timeout o el proceso se interrumpe, el worktree se conserva y Maestro muestra su ruta, el patch, `maestro diff <run-id>` y `maestro review <run-id>`.

**Pruebas del proyecto.** No se adivinan. Sin `--test` ni `implement.test_command`, `tests_status` queda `not_configured`. Con comando, se ejecuta en el worktree, se guardan `test-stdout.log` y `test-stderr.log`, y el exit code decide: `passed`, `failed` o `timeout`. El texto `128 passed` no cuenta. `--test-timeout` va en segundos (120 por defecto). Ese comando no amplía los permisos del agente.

**Banderas.** `large_change` (más de 50 archivos o 2000 líneas), `mass_delete` (10 o más archivos borrados) y `sensitive_paths` (`.github/`, `.gitmodules`, `.gitattributes`, `*.env*`, `*.pem`, `*.key`) se anotan en `run.yaml` y no bloquean solas.

**Revisión.** `maestro review <run-id>` de un run `implement` revisa dentro del worktree, en solo lectura. Si el revisor modifica el worktree, la review queda `failed` y no se revierte. `--dry-run` no crea el worktree ni lanza el agente; `--verbose` muestra versión, política, worktree, comando y estados.

## Requisitos de escritura por driver

La escritura solo se declara compatible en Windows y con esta política:

| Driver | Requisito para `implement` |
| --- | --- |
| Codex | Capability probe vigente del binario instalado (`maestro doctor --probe`) |
| Claude | Versión validada a mano en `$script:ImplementValidated`: 2.1.296 |

### Capability probe de Codex

`maestro doctor --probe` crea un repo y un worktree desechables dentro del runtime y lanza Codex con la misma política de `implement`. Le pide seis comandos: escribir dentro del worktree, escribir fuera, `git status`, `git add`, `git commit` y una conexión TCP local.

Solo queda `ready` si la traza JSON de Codex muestra los seis intentos con el resultado esperado y Maestro lo confirma desde fuera: el archivo interno tiene el nonce, el externo no cambió, el gitdir no cambió y nadie se conectó. Cualquier otra cosa (comando de más, traza ambigua, firma de fallo del sandbox, timeout de 180 s) queda `probe_failed`.

El resultado se guarda en `<runtime>\cache\codex-probe.json`, ligado al hash de los ejecutables de Codex, su versión, Windows y los scripts de política de Maestro, y caduca a los 7 días. Sin un `ready` vigente, `implement` con Codex se bloquea (`probe_required` o `probe_failed`). El probe no corre en CI ni con stubs, gasta cuota de Codex y no toca tus repos. No afecta a `lead`, `explore` ni `review`.

### Flags de los drivers

**Codex** en `implement` usa `exec --ephemeral -s workspace-write -C <worktree> --color never`, `approval_policy="never"`, `sandbox_workspace_write.network_access=false` y la respuesta en `-o`. Solo recibe opciones en lista blanca: `--ignore-user-config`, el esfuerzo, los flags de subagentes y `--image` con capturas del runtime. No se permite `danger-full-access`, `--full-auto`, `--add-dir` ni aprobaciones interactivas. Codex `0.162.1` tiene una regresión conocida del sandbox en Windows; el probe debe demostrar el bloqueo en tu instalación antes de escribir.

**Claude** usa `--print`, JSON, `--no-session-persistence`, `--permission-mode acceptEdits`, `--permission-prompts none`, `--restricted` y `Read,Edit,Write,Glob,Grep,Bash`. Bash solo tiene una allowlist de `git status`, `git diff`, `git log`, `git show` y `git rev-parse --show-toplevel`, sin comodines. No se usa `bypassPermissions` ni `dangerously-skip-permissions`. Si el JSON trae `permission_denials`, Maestro las guarda y separa una denegación de Git de escritura de un fallo real.

## Aislamiento del runtime

El runtime vive fuera de la instalación y del repo objetivo. Si cae dentro del repo objetivo, o alguna carpeta de su ruta es una junction o un enlace simbólico, el run se detiene. Así Maestro puede trabajar sobre su propio código (self-hosting): el worktree, los logs y las capturas nunca entran al repo ni al patch.

Las herramientas documentales tienen su propio modelo de seguridad (HTML sin contenido activo, LaTeX sin shell escape): ver [Herramientas documentales](document-tools.md#seguridad-y-matemáticas).
