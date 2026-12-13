# Takopi Explorer — Acceso a archivos en iOS 27 (rama experimental)

## Implementación actual
- Inicio → **Almacenamiento local**: abre Takopi Files directamente; si existe una carpeta local autorizada anteriormente, la abre con un toque.
- Inicio → **iCloud**: reutiliza una carpeta de iCloud Drive previamente autorizada. La primera vez (o si iOS revocó el permiso), se usa el selector del sistema. Los permisos persistentes siguen gestionados por `SecurityScopedFolderStore`.
- Presionar una tarjeta prolongadamente permite agregar otra carpeta.
- **Explorar rutas del sistema**: vista independiente de **solo lectura** con indicador explícito de error si no se puede enumerar un directorio. Omite symlinks, limita cada listado a 500 elementos y no ofrece escritura, borrado ni exportación.
- No se modifica la bóveda, ni se inicia SSH, WebDAV o servicios en segundo plano.

## Límites confirmados
Este cambio **NO** porta los exploits de WQFiles y **NO** garantiza lectura sin permisos de carpetas fuera del sandbox. Un bookmark válido previamente concedido evita repetir el selector; no crea permisos nuevos. En iCloud Drive, archivos exclusivamente en la nube pueden necesitar descarga/autorización por iOS.

Referencias de la fuente proporcionada por el usuario: `WQFiles-0.9.70.zip`.
WQFiles documenta que `worse_query` requiere un App Group válido en las versiones compatibles de iOS y `hotd0g` usa un carrier FileProvider en iOS 27; tampoco permite abrir arbitrariamente los paquetes `.app`. Sus implementaciones son GPL-3.0-or-later. No se ha importado ese código en Takopi (MIT).

## Pruebas recomendadas en iPhone
1. En una instalación nueva, abrir Almacenamiento local: debe entrar a Takopi Files sin mostrar el selector.
2. En iCloud, seleccionar una carpeta y cerrar/reabrir la aplicación; el siguiente toque debe abrir la carpeta guardada, sin volver a pedir permiso mientras el bookmark siga vigente.
3. Mantener presionada la tarjeta iCloud: debe permitir agregar una segunda carpeta.
4. Abrir Explorar rutas del sistema. Una ruta denegada debe indicar «Sin acceso», no aparecer engañosamente vacía.
5. Comprobar que la nueva vista no ofrece edición, eliminación, copia ni controles de permisos.
6. Verificar que Takopi Vault y PC Bridge mantienen su comportamiento.

## Pendiente antes de integrar métodos externos
Auditar la implementación y los binarios; resolver obligaciones de licencia GPL respecto a Takopi MIT; verificar entitlements y firma real; limitar cualquier acceso avanzado a acciones iniciadas por el usuario; probar en un dispositivo secundario antes de distribuir. No declarar «sandbox escape funcional» sin una prueba real en el iPhone.
