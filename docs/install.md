# Instalación, diagnóstico y actualizaciones

[← Índice](README.md)

## Instalar y quitar

Desde la carpeta donde quieras conservar Maestro, clona el repositorio con Git:

```powershell
git clone https://github.com/ErvingMiranda/Maestro-CLI.git Maestro
Set-Location .\Maestro
```

Si partes de una release, comprueba que el tag y su commit sean los que quieres instalar. Conserva esta carpeta mientras la función `maestro` apunte a ella. [Releases públicas](https://github.com/ErvingMiranda/Maestro-CLI/releases).

- Para la **interfaz gráfica**, usa Windows PowerShell 5.1 (`powershell.exe`) en modo `-STA`.
- Para la **CLI** puedes usar PowerShell 7 (`pwsh`) o Windows PowerShell 5.1. Si trabajas en `pwsh`, instala la función en el perfil de ese PowerShell.

Desde la terminal donde quieras tener `maestro`, ejecuta el instalador. Escribe una función en el perfil de ese host (`$PROFILE`) que llama al `scripts\maestro.ps1` de esta carpeta. El PATH del sistema se conserva.

```powershell
.\scripts\install-maestro.ps1
```

Abre una terminal nueva del mismo PowerShell o ejecuta `. $PROFILE` para cargarlo. Comprueba la versión y la copia activa en esa terminal:

```powershell
maestro --version
Get-Command maestro | Select-Object CommandType, Definition
```

La definición de la función muestra qué `scripts\maestro.ps1` ejecuta. Dentro de ese clon, `git remote get-url origin` identifica el remoto y `git rev-parse HEAD` el commit instalado. Si instalas la función desde otra copia, el instalador actualiza su ruta en ese perfil.

Puedes probar la GUI y la demo local desde el clon antes de instalar. La demo usa datos ficticios y funciona sin cuenta ni conexión. En la GUI está en **Academia → Ver demo**. [Guía de Academia](academia.md#demo-sin-cuenta).

```powershell
powershell.exe -NoProfile -STA -File .\scripts\maestro.ps1 gui
pwsh -NoProfile -File .\scripts\maestro.ps1 academia --demo
```

Para la demo desde Windows PowerShell 5.1, sustituye `pwsh` por `powershell.exe`. Para quitar la función del perfil, ejecuta `.\scripts\uninstall-maestro.ps1` en el mismo host y abre una terminal nueva.

Maestro usa las sesiones ya iniciadas en Codex CLI y Claude Code. Mantén las claves fuera del repositorio. Si PowerShell bloquea el instalador, revisa la política de ejecución de tu entorno antes de continuar.

## Ayuda, versión y códigos de salida

`maestro --help` o `maestro help` muestran la ayuda global. `maestro <comando> --help` muestra uso, argumentos, opciones, defaults y ejemplos de ese comando, por ejemplo `maestro orchestrate --help` o `maestro view --help`.

`maestro --version` imprime la versión de la CLI, la misma cadena que usa `maestro update`. La versión se declara en `$script:MaestroVersion` dentro de `scripts/maestro.ps1`. Las versiones se comparan numéricamente: `0.2` y `0.2.0` son iguales, y `0.10.0` es mayor que `0.9.0`. El campo `version` de `config/maestro.yaml` identifica la versión de la política, no la del programa.

| Código | Significado |
| --- | --- |
| `0` | Correcto |
| `1` | Fallo |
| `2` | Uso inválido |
| `3` | Límite de uso del agente |

En Windows PowerShell 5.1, `maestro` sin argumentos abre la GUI desde una terminal interactiva. Con entrada o salida redirigida ejecuta `check`.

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

Comprueba la ruta de la función y el remoto del clon activo antes de actualizar. En ese clon, anota el commit actual con `git rev-parse HEAD`, por si quieres volver a esa revisión.

```powershell
maestro update --check
maestro update
maestro --version
```

`--check` consulta si hay una versión disponible. `maestro update` pide confirmación antes de cambiar los archivos del clon activo, incluso si ejecutaste el comando desde otra carpeta. `--yes` omite la pregunta. `--force` permite actualizar cuando la versión disponible coincide con la instalada. Se mantienen las comprobaciones de cambios locales, historial y versión.

El actualizador usa el remoto Git de la rama de seguimiento o, si la rama no tiene uno, el remoto y su rama predeterminada. Git usa el acceso que ya tienes configurado. El comando obtiene el código del remoto, sin descargar una GitHub Release ni verificar firmas o checksums. Si hay cambios en archivos versionados o commits locales que el remoto no contiene, la actualización se detiene. Las preferencias guardadas desde la aplicación viven en `%LOCALAPPDATA%\Maestro\config.yaml`.

## Volver a una revisión anterior

Si fallan la instalación de los archivos o la comprobación de la versión nueva, el actualizador intenta restaurar el commit previo. Si informa que no pudo restaurarlo, revisa `git status` y `git reflog` en el clon instalado.

Para volver manualmente, clona el repositorio en otra carpeta permanente. Dentro de ese clon, usa `git switch --detach` con el SHA verificado de la revisión anterior. Comprueba la versión con `.\scripts\maestro.ps1 --version` y ejecuta `.\scripts\install-maestro.ps1` desde esa copia, en el PowerShell donde usas `maestro`. Recarga el perfil y comprueba de nuevo la versión y la ruta de la función. Así puedes conservar el clon actualizado y elegir cuál usar.

Actualizar Maestro o volver a apuntar la función del perfil cambia el código que se ejecuta. Las preferencias locales y las credenciales guardadas de Moodle, Codex CLI y Claude Code permanecen en sus respectivos almacenes.
