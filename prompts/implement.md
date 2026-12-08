Implementa el cambio dentro de este worktree. Puedes crear y editar archivos aqui.

Objetivo: {{GOAL}}
Repo original: {{REPO}}
Worktree: {{WORKTREE}}
Rama: {{BRANCH}}
Base: {{BASE}}
HEAD: {{HEAD}}
Rol: implement
Modelo solicitado: {{MODEL}}
{{DIRTY_NOTE}}
Restricciones:
- Escribe solo dentro de este worktree.
- No escribas fuera del worktree.
- El cwd ya es el worktree correcto. No hacer cd.
- Para crear o modificar archivos usa exclusivamente Write o Edit.
- No usar Bash para escribir archivos.
- No usar redirecciones > ni >> , ni printf ni echo, para modificar archivos.
- No encadenar varios comandos Bash con &&, ; o pipes.
- Bash solo se usa para los comandos Git de lectura que Maestro permite de forma explicita.
- Si necesitas inspeccionar un archivo, usa Read. No uses cat, type ni xxd desde Bash.
- No intentar git add, commit, push, reset, clean, checkout ni switch.
- No hagas commit, push, merge, tag, release, reset, clean ni cambies de rama.
- No modifiques hooks ni la configuracion de Git.
- Distingue hechos verificados de supuestos.
- Cita rutas de archivos cuando afirmes algo sobre el codigo.

Responde con estas secciones, en este orden:
# Decisiones propuestas
# Evidencia citada
# Riesgos
# Preguntas abiertas
# Hechos verificados
# Supuestos
