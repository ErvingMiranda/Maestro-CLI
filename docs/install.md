# Instalación, diagnóstico y actualizaciones

[← Índice](README.md)

## Instalar y quitar

El instalador agrega una función `maestro` al perfil de PowerShell del usuario que lo ejecuta. No modifica el PATH del sistema y no se ejecuta solo.

```powershell
powershell -NoProfile -File .\scripts\install-maestro.ps1
powershell -NoProfile -File .\scripts\uninstall-maestro.ps1
```

Después de instalar, abre una terminal nueva o carga el perfil con `. $PROFILE`, y prueba `maestro --help`. Usa el mismo PowerShell con el que trabajas: el instalador escribe el perfil de ese proceso (`$PROFILE`), no el de otro host.

Sin instalar, el mismo programa se llama directamente:

```powershell
powershell.exe -NoProfile -STA -File .\scripts\maestro.ps1 gui
powershell.exe -NoProfile -File .\scripts\maestro.ps1 academia --demo
```

**Política de ejecución.** Con RemoteSigned, estos archivos locales corren sin cambiarla. Si una política más estricta los bloquea, usa `powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\maestro.ps1 check`. Eso no guarda la política.

Maestro no instala ni cambia de versión ningún CLI de agentes. Claude Code y Codex usan la sesión que ya tengas; no pongas API keys en este directorio. Maestro no toca la configuración global de Claude ni de Codex.

Para instalar desde una release, verifica primero el tag y el commit en el [repositorio público](https://github.com/ErvingMiranda/Maestro-CLI), y ejecuta el instalador desde esa copia. Conserva la carpeta mientras uses la función del perfil. Si actualizas una copia que ya indica la misma versión, comprueba su remoto y considera `maestro update --force`.

## Ayuda, versión y códigos de salida

`maestro --help` o `maestro help` muestran la ayuda global. `maestro <comando> --help` muestra uso, argumentos, opciones, defaults y ejemplos de ese comando, por ejemplo `maestro orchestrate --help` o `maestro view --help`.

`maestro --version` imprime la versión de la CLI, la misma cadena que usa `maestro update`. La única fuente es `$script:MaestroVersion` en `scripts/maestro.ps1`; en Maestro 0.9.0 devuelve `0.9.0`. Las versiones se comparan numéricamente: `0.2` y `0.2.0` son iguales, y `0.10.0` es mayor que `0.9.0`. El campo `version` de `config/maestro.yaml` identifica la versión de la política, no la del programa.

| Código | Significado |
| --- | --- |
| `0` | Correcto |
| `1` | Fallo |
| `2` | Uso inválido |
| `3` | Límite de uso del agente |

`maestro` sin argumentos abre la GUI desde una terminal interactiva. Con entrada o salida redirigida ejecuta `check`.

## Diagnóstico: `maestro doctor`

`maestro doctor` comprueba el entorno y no modifica nada.

```text
[OK] Git
[OK] Repositorio detectado
[OK] Codex CLI
[--] Claude CLI disponible pero no seleccionado
[OK] config/maestro.yaml
[OK] prompts

Maestro esta listo.
```

`[OK]` es correcto, `[--]` es información, `[!!]` es una advertencia y `[XX]` es un error. Si falta el CLI que no está elegido, Maestro avisa y sigue. Si falta el driver elegido, Git, la configuración o un prompt, doctor termina en error.

Si puede consultar el remoto Git de la instalación y hay una versión más nueva, lo avisa sin cambiar el resultado:

```text
[!] Maestro 0.2.0 - disponible 0.3.0

Ejecuta `maestro update` para actualizar.
```

Sin red, sin remoto, o si la consulta supera unos segundos, doctor muestra `[--] No fue posible comprobar actualizaciones` y sigue. Esa línea no es un error.

`maestro doctor --probe` comprueba el sandbox de Codex antes de `implement`; ver [Seguridad](security.md#capability-probe-de-codex). `maestro check` es la lista corta de `git`, `node`, `npm`, `claude` y `codex`.

## Actualizar

```powershell
maestro update --check
maestro update
```

`--check` solo consulta. `maestro update` pregunta antes de cambiar archivos. `--yes` omite esa pregunta y conserva las comprobaciones. `--force` reinstala la versión más reciente aunque el número coincida; no ignora errores, cambios locales ni un remoto más antiguo.

La fuente es el remoto Git del clon donde está instalado Maestro: el upstream de la rama, o `origin` y su rama por defecto. `maestro update` no descarga una GitHub Release ni un checksum: la confianza es la de ese remoto. Git comprueba el acceso que ya tengas; Maestro no verifica checksums ni firmas.

Hace falta Git, y que el comando apunte a ese clon. La función del perfil llama a `scripts/maestro.ps1`; `maestro update` actualiza esa carpeta aunque el directorio actual sea otro.

Si hay cambios en archivos de Maestro, o commits que el remoto no tiene, se detiene y no reemplaza nada. Los archivos sin seguimiento no bloquean. Si la versión final no coincide, vuelve al commit anterior. Guardar desde `maestro config` o la GUI no cuenta: tus preferencias viven en `%LOCALAPPDATA%\Maestro\config.yaml`. Editar `config/maestro.yaml` a mano sí cuenta como cambio local: confirma o revierte antes de actualizar.

Configuración, ayuda y consulta de artefactos locales funcionan sin red. Las ejecuciones de Codex y Claude necesitan acceso a sus servicios, y `update` consulta el remoto.
