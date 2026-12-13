# Takopi Explorer · iOS 27 sandbox filesystem

## Rama experimental actual
En esta rama Takopi incluye los fuentes originales de `worse_query` y
`hotd0g` (ambos GPL-3.0-or-later), más el puente
`SolidSecViewer/TakopiSandboxBridge.m` y la interfaz
`TakopiSystemFilesView.swift`, accesible desde Inicio → Explorar archivos
del sistema.

La interfaz intenta permitir explorar, leer y editar texto, copiar, renombrar,
crear carpetas, exportar y eliminar archivos; los cambios de contenido y
eliminaciones hacen un respaldo en Documents/TakopiSystemBackups antes de
escribir/borrar. Las operaciones se inician desde la interfaz. No hay servicios
SSH ni WebDAV automáticos.

**Esto es una integración de código fuente, NO una prueba de funcionamiento
del escape en un dispositivo real.** El alcance definitivo depende de iOS,
la firma y los permisos del usuario mobile. El acceso a archivos de root,
Keychain y otras rutas sigue restringido.

## Cómo se elige el método
- `worse_query`: solo si hay un App Group **dedicado a Takopi** que la firma
  instalada autoriza. Nunca utilizar el App Group de SideStore/LiveContainer:
  el PoC original altera temporalmente Library/Caches de ese grupo.
- `hotd0g`: alternativa para los directorios de Containers, Media y Library
  que cubre el PoC; en iOS 27 puede requerir un FileProvider carrier válido.
- Si se niega el acceso, mostrar un error explícito, no una carpeta vacía.

## Explorador: funciones tipo WQ Files

La pantalla **Inicio → Explorar archivos del sistema** incluye herramientas de gestión
inspiradas en WQ Files, integradas en la interfaz nativa de Takopi:

- Búsqueda por nombre **dentro de la carpeta abierta** (todavía no recursiva).
- Ordenamiento por nombre, fecha de modificación y tamaño; favoritos y recientes.
- **Información** de archivo o carpeta: tamaño, fechas, propietario, grupo, permisos e inodo.
- Vista hexadecimal **de solo lectura**, en páginas de 256 bytes, con offset decimal o hexadecimal.
  El parser `WQHexParseOffset` procede de `kolbicz/WQFiles/WQHexViewerHelpers.h` (GPL-3.0).
- Inspector de `.plist` **solo lectura**, compatible con plist binario y XML:
  muestra claves, tipos y valores con límites de 2 MB y 400 filas.
  Todavía no edita ni vuelve a guardar archivos plist.
- Copiar, duplicar y mover sin sobrescribir elementos existentes; navegar a una ruta
  admitida. Se conserva el editor de texto, el historial de respaldos y la exportación.
- **Importar archivos** con el selector de iOS, manteniendo el acceso temporal al
  documento seleccionado y rechazando destinos que ya existen.
- Créditos discretos bajo **Acceso avanzado → Créditos y licencias**.

El visor hexadecimal es de solo lectura; **no** se han portado aún el editor de plists,
el editor SQL, el gestor completo de apps, el limpiador de caché, el servidor Wi-Fi ni
los archivos ZIP de WQ Files. Tampoco se ha verificado el acceso real en iOS 27.
Las escrituras rechazan los enlaces simbólicos encontrados dentro de la ruta,
impiden borrar/mover/renombrar las carpetas raíz y no sobrescriben archivos al
copiar, importar o mover. Se requieren pruebas de estas protecciones en iOS.

No interpretar las nuevas opciones como permisos adicionales; todos los archivos
pasan por los controles de acceso ya existentes en Takopi.

## Pendiente para darlo por listo
1. Compilar el proyecto iOS y corregir warnings/errores.
2. Probar en un dispositivo secundario con la firma real.
3. Verificar ambos métodos por separado, lectura y escritura en un archivo de
   prueba creado para ello.
4. Comprobar qué rutas y permisos tiene LiveContainer, sin asumir que el guest
   hereda entitlements del host.
5. Revisar la licencia GPL del ejecutable combinado antes de cualquier release.

Consulta `docs/TAKOPI_SANDBOX_GPL.md`. No se ha liberado una release.
