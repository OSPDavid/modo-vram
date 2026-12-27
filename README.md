# Modo VRAM

Launcher para Windows que libera la memoria de video (VRAM) que ocupan el escritorio y las apps mientras juegas. Pensado para GPU con poca VRAM, como las de 8 GB.

## Qué hace

- Muestra cuánta VRAM usa cada programa abierto.
- Cierra las apps que elijas y, si quieres, el escritorio de Windows (barra de tareas, inicio y widgets).
- Puede abrir el juego después de liberar la memoria.
- Restaura el escritorio al salir del juego y te dice cuánta VRAM llegó a usar.

No modifica el registro, los drivers ni los archivos del juego, y no necesita permisos de administrador.

## Qué no hace

No entrega el 100 % de la VRAM: Windows y el driver siempre reservan una parte. Lo que ganas depende de lo que tengas abierto.

## Requisitos

- Windows 10 u 11 de 64 bits
- Probado con una NVIDIA RTX 5060 de 8 GB. En otras GPU debería funcionar, pero no se ha probado.

## Instalación

1. Pulsa **Code > Download ZIP** y descomprime la carpeta.
2. Deja `ModoVRAM.bat` y `ModoVRAM.ps1` juntos.
3. Abre `ModoVRAM.bat`.

Windows puede mostrar un aviso porque el script no está firmado. El código está completo en `ModoVRAM.ps1` para que lo revises antes de ejecutarlo.

## Uso

**Guarda tu trabajo antes de empezar.**

1. Elige el juego en la lista de la izquierda:
   - **Abiertos ahora:** el juego ya está corriendo.
   - **Mis juegos:** agrega el `.exe` o el acceso directo. Se abre con la VRAM ya libre, que es lo recomendado.
2. A la derecha, desmarca lo que no quieras cerrar. Se recuerda para la próxima vez.
3. Pulsa **Liberar VRAM** o **Liberar y jugar**.

Al cerrar el juego vuelve el escritorio. Las apps cerradas no se vuelven a abrir solas.

### Antes de cerrar, ten en cuenta

- **Sunshine** o similares: se corta el streaming a otros dispositivos.
- **NVIDIA Overlay:** no podrás grabar clips.
- **Voicemod** y similares: pierdes el efecto de voz y quizá el micrófono virtual.

## Problemas

| Problema | Solución |
|---|---|
| Me quedé sin escritorio | `Ctrl + Shift + Esc` > Ejecutar nueva tarea > `explorer` |
| El botón está apagado | Selecciona el juego en la lista de la izquierda |
| No abre o da error | Revisa `registro.txt`, en la misma carpeta |
| Las cifras por app suman más que el total | Es normal: Windows cuenta más de una vez la memoria compartida |

## Archivos que crea

- `config.json`: tus juegos y preferencias.
- `registro.txt`: sesiones y errores.

Los dos se quedan en tu PC. Incluyen nombres y rutas de tus programas, así que no los publiques.
