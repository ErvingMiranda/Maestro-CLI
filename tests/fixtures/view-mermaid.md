# Vista local de prueba

Texto antes de los diagramas.

```mermaid
flowchart LR
    A[Inicio local] --> B[Fin local]
```

```mermaid
flowchart LR
    A --> [
```

### Texto entre diagramas

```mermaid
sequenceDiagram
    participant U as Estudiante
    participant M as Maestro
    U->>M: Consulta local
```

```mermaid
%%{init: {"securityLevel": "loose"}}%%
flowchart LR
    A --> B
```

![Imagen relativa](fixture.png)
![Imagen remota](https://blocked.example.invalid/fixture.png)

```text
flowchart LR
    A --> B
```

<script>document.body.dataset.inputScript = "ejecutado";</script>

Texto después de los diagramas.
