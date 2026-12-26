# MiNode

Monitor ligero de procesos de **node** en la barra de menú de macOS. Sin dependencias.

## Funciones

- Icono ⬡ en la barra de menú con el número de procesos de node activos (se actualiza cada 5 s).
- Al hacer clic se abre un panel con una fila por proyecto. Clic en la fila para ver la carpeta, los procesos hijos y más acciones; clic en el puerto para abrirlo en el navegador.
- Agrupa cada árbol de procesos (`pnpm dev` → `tsx watch` → `node …`) en una sola entrada, con el nombre del proyecto (`name` del `package.json` o la carpeta), los **puertos** en los que escucha y el comando.
- Por proceso: PID, tiempo activo, CPU y memoria de todo el árbol, y los procesos hijos.
- Acciones: abrir `http://localhost:<puerto>`, mostrar en Finder, abrir en Terminal, copiar PID o comando, **Detener** (SIGTERM a todo el árbol) o **Forzar cierre** (SIGKILL).
- **Detener todos** (pide confirmación).
- Se abre al arrancar la Mac (desactivable en ⚙).

## Compilar e instalar

```sh
./build.sh
```

Para regenerar el icono: `swift tools/make_icon.swift && iconutil -c icns AppIcon.iconset && rm -rf AppIcon.iconset`

## Requisitos

- macOS 14 Sonoma o posterior (Apple Silicon)

## Licencia

MIT. Ver [LICENSE](LICENSE).
