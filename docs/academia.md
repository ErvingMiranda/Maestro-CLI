# Academia

[Índice](README.md)

## Demo sin cuenta

En **Academia**, elige **Ver demo** para explorar tareas y vencimientos ficticios. La demo funciona sin conexión, no incluye fotos ni datos reales y no realiza descargas ni entregas. También puedes probar la agenda y la lista de pendientes en la terminal:

```powershell
maestro academia --demo
maestro academia pendientes --demo
maestro academia --help
```

Sin instalar, sustituye `maestro` por `powershell.exe -NoProfile -File .\scripts\maestro.ps1` desde la carpeta del proyecto. Los [ejemplos del visor](../tests/fixtures/view-static.html) y los [datos simulados de Moodle](../tests/fixtures/FakeMoodleTaskHttp.cs) también están en el repositorio.

## Conectar tu Moodle

1. En **Academia**, abre **Conectar Moodle**. Escribe la URL HTTPS oficial del sitio, con su subdirectorio si lo tiene.
2. Introduce tu usuario y contraseña en la ventana. El acceso directo requiere el servicio móvil habilitado. Si tu institución pide iniciar sesión en el navegador o usa SSO, entra por el sitio oficial.
3. Activa **Recordar sesión en este equipo** si quieres consultar desde la CLI. Windows guarda el token asociado al sitio y al usuario en su Administrador de credenciales. Escribe contraseñas y tokens únicamente en los campos previstos, fuera de argumentos, YAML, chats y archivos del repositorio.

**Volver** cierra la consulta activa. Si guardaste la sesión y quieres retirarla, elimina la credencial correspondiente desde el Administrador de credenciales de Windows y revócala en Moodle si corresponde.

## Pendientes y asistencia

Con una sesión guardada desde la GUI, usa la misma dirección y el mismo usuario. Estos valores de ejemplo son ficticios.

```powershell
$sitio = 'https://moodle.example.test/campus'
$cuenta = 'estudiante-ficticio'
maestro academia pendientes --url $sitio --cuenta $cuenta
maestro academia asistencia --url $sitio --cuenta $cuenta
```

**Pendientes** muestra curso, tarea, vencimiento y estado. Incluye borradores, tareas sin fecha y estados que Moodle aún no confirma.

En la agenda de la aplicación, despliega **Asistencia** y elige un curso. El selector muestra las actividades visibles de ese curso. Si Moodle publica una actividad por semana, verás cada semana con su enlace para abrirla en Moodle. Cuando está disponible el resumen móvil, Maestro indica las sesiones registradas por el docente y el total programado. Consulta tus faltas y tu asistencia por fecha en Moodle.

## Descargas y entregas

- Los adjuntos de la consigna y los archivos de entregas confirmadas se muestran por separado. Puedes descargar los archivos que tu conexión y tus permisos permiten, en la carpeta que elijas.
- Para editar una entrega grupal, elige **Abrir actividad en Moodle**. Completa la edición en el navegador.
- En tareas individuales compatibles, Maestro muestra los archivos y el efecto de la acción antes de pedir confirmación. Según la tarea, se guarda un borrador o se confirma un envío para calificación. Si no se puede verificar el resultado, consulta el estado en Moodle antes de repetir.
- **Delegar** guarda una preparación local para una tarea de estudio. Tú decides si la usas después. La acción no inicia agentes ni envía el encargo a Orca.

## Token avanzado para la agenda clásica

Si soporte te proporciona un token autorizado para Web services, puedes usar la agenda de solo lectura. Indica el endpoint HTTPS completo y escribe el token en la entrada oculta de `recordar`. Este registro es distinto de la sesión móvil.

```powershell
$endpoint = 'https://moodle.example.test/campus/webservice/rest/server.php'
maestro academia moodle recordar --url $endpoint
maestro academia moodle agenda --url $endpoint
maestro academia moodle estado
maestro academia moodle olvidar
```

`estado` informa si el registro existe. `olvidar` lo elimina de Windows. Para invalidar el token en Moodle, revócalo en el servicio.

## Referencia

Roberto (robertofabiot) y su proyecto [moodle-mcp](https://github.com/robertofabiot/moodle-mcp) sirvieron como referencia para la integración. Academia llama directamente a las APIs de Moodle con .NET y funciona sin el servidor MCP.
