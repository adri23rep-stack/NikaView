import SwiftUI
import UIKit
import UniformTypeIdentifiers

// WQFiles-compatible filesystem workspace inside Takopi Explorer.
// Files are never changed by browsing: every mutation needs an explicit action.
struct TakopiSystemFilesView: View {
    private struct Entry: Identifiable {
        let path: String
        let name: String
        let isDirectory: Bool
        let isSymbolicLink: Bool
        let size: Int64
        let modified: TimeInterval
        var id: String { path }
    }
    private struct EditorTarget: Identifiable {
        let path: String
        var id: String { path }
    }
    private struct ShareTarget: Identifiable {
        let url: URL
        var id: String { url.absoluteString }
    }

    private let roots: [(name: String, path: String, icon: String)] = [
        ("Aplicaciones", "/private/var/mobile/Containers", "square.grid.2x2"),
        ("Almacenamiento", "/private/var/mobile/Media", "internaldrive"),
        ("Biblioteca", "/private/var/mobile/Library", "books.vertical"),
        ("iCloud", "/private/var/mobile/Library/Mobile Documents", "icloud"),
        ("Datos del sistema", "/private/var/containers/Data/System", "gear"),
        ("Grupos del sistema", "/private/var/containers/Shared/SystemGroup", "lock.shield")
    ]

    @Environment(\.dismiss) private var dismiss
    @AppStorage("Takopi.iOS27.dedicatedAppGroup") private var appGroup = ""
    @State private var path = "/private/var/mobile/Containers"
    @State private var entries: [Entry] = []
    @State private var method = ""
    @State private var notice: String?
    @State private var backupNotice: String?
    @State private var truncated = false
    @State private var loading = false
    @State private var operationRunning = false
    @State private var selected: Entry?
    @State private var editorTarget: EditorTarget?
    @State private var editorText = ""
    @State private var editorOriginalText = ""
    @State private var showNewFolder = false
    @State private var showRename = false
    @State private var showCopy = false
    @State private var showMove = false
    @State private var showGoToPath = false
    @State private var showImport = false
    @State private var targetPath = ""
    @State private var showDelete = false
    @State private var showSettings = false
    @State private var inputName = ""
    @State private var shareTarget: ShareTarget?
    @State private var infoTarget: EditorTarget?
    @State private var fileInfo: [(key: String, value: String)] = []
    @State private var plistTarget: EditorTarget?
    @State private var plistRows: [(key: String, type: String, value: String, depth: Int)] = []
    @State private var plistFormat = ""
    @State private var plistTruncated = false
    @State private var plistNotice: String?
    @State private var hexTarget: EditorTarget?
    @State private var hexText = ""
    @State private var hexOffset = "0x0"
    @State private var hexPosition: UInt64 = 0
    @State private var hexSize: UInt64 = 0
    @State private var hexNotice: String?
    @State private var searchText = ""
    @State private var sortBy = 0
    @AppStorage("Takopi.WQFiles.favorites") private var storedFavorites = "[]"
    @AppStorage("Takopi.WQFiles.recents") private var storedRecents = "[]"

    private func isBase(_ folder: String) -> Bool {
        roots.contains { $0.path == folder }
    }
    private func pathWithinRoot(_ folder: String) -> Bool {
        roots.contains { $0.path == folder || folder.hasPrefix($0.path + "/") }
    }
    private var parent: String {
        (path as NSString).deletingLastPathComponent
    }
    private func decodePaths(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let paths = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return paths.filter { pathWithinRoot($0) }
    }
    private func encodePaths(_ paths: [String]) -> String {
        guard let data = try? JSONEncoder().encode(paths),
              let result = String(data: data, encoding: .utf8) else { return "[]" }
        return result
    }
    private var favorites: [String] { decodePaths(storedFavorites) }
    private var recents: [String] { decodePaths(storedRecents) }
    private func toggleFavorite(_ entryPath: String) {
        var paths = favorites
        if paths.contains(entryPath) { paths.removeAll { $0 == entryPath } }
        else { paths.insert(entryPath, at: 0) }
        storedFavorites = encodePaths(Array(paths.prefix(60)))
    }
    private func remember(_ entryPath: String) {
        var paths = recents.filter { $0 != entryPath }
        paths.insert(entryPath, at: 0)
        storedRecents = encodePaths(Array(paths.prefix(30)))
    }
    private var visibleEntries: [Entry] {
        let filtered = entries.filter {
            searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText)
        }
        return filtered.sorted { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
            switch sortBy {
            case 1: return lhs.modified == rhs.modified
                ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                : lhs.modified > rhs.modified
            case 2: return lhs.size == rhs.size
                ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                : lhs.size > rhs.size
            default: return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Ubicaciones") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(roots.indices, id: \.self) { index in
                                let root = roots[index]
                                Button {
                                    path = root.path
                                } label: {
                                    Label(root.name, systemImage: root.icon)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 8)
                                        .background(root.path == path
                                            ? Color.accentColor.opacity(0.18)
                                            : Color.secondary.opacity(0.10), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                Section {
                    Text(path)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.shield")
                        Text(method.isEmpty ? "Comprobando acceso…" : "Acceso: " + method)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if pathWithinRoot(parent) {
                        Button {
                            path = parent
                        } label: {
                            Label("Subir una carpeta", systemImage: "arrow.up.left")
                        }
                    }
                }
                if loading {
                    ProgressView("Abriendo carpeta…")
                }
                if let notice {
                    Section {
                        Label(notice, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
                if let backupNotice {
                    Section {
                        Text(backupNotice)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                if truncated {
                    Text("Mostrando las primeras 500 entradas.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !favorites.isEmpty {
                    Section("Favoritos") {
                        ForEach(Array(favorites.prefix(5)), id: \.self) { favorite in
                            Button {
                                openSavedPath(favorite)
                            } label: {
                                Label((favorite as NSString).lastPathComponent, systemImage: "star.fill")
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                if !recents.isEmpty {
                    Section("Recientes") {
                        ForEach(Array(recents.prefix(4)), id: \.self) { recent in
                            Button {
                                openSavedPath(recent)
                            } label: {
                                Label((recent as NSString).lastPathComponent, systemImage: "clock")
                                    .lineLimit(1)
                            }
                        }
                    }
                }

                Section("Contenido") {
                    ForEach(visibleEntries) { entry in
                        Button {
                            if entry.isSymbolicLink {
                                notice = "No se siguen enlaces simbólicos."
                            } else if entry.isDirectory {
                                remember(entry.path)
                                path = entry.path
                            } else {
                                remember(entry.path)
                                openEditor(entry)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.isSymbolicLink ? "link"
                                      : entry.isDirectory ? "folder.fill" : "doc.text")
                                    .foregroundStyle(entry.isDirectory ? Color.accentColor : Color.secondary)
                                Text(entry.name)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Spacer()
                                if entry.isDirectory {
                                    Image(systemName: "chevron.right")
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if !entry.isSymbolicLink {
                                if !entry.isDirectory {
                                    Button("Editar texto", systemImage: "pencil") { openEditor(entry) }
                                }
                                Button(favorites.contains(entry.path) ? "Quitar favorito" : "Añadir a favoritos",
                                       systemImage: favorites.contains(entry.path) ? "star.slash" : "star") {
                                    toggleFavorite(entry.path)
                                }
                                Button("Información", systemImage: "info.circle") { showInfo(entry) }
                                Button("Copiar ruta", systemImage: "doc.on.clipboard") {
                                    UIPasteboard.general.string = entry.path
                                }
                                if !entry.isDirectory {
                                    if entry.name.lowercased().hasSuffix(".plist") {
                                        Button("Ver propiedades", systemImage: "list.bullet.rectangle") {
                                            showPlist(entry)
                                        }
                                    }
                                    Button("Ver hexadecimal", systemImage: "number") { showHex(entry) }
                                }
                                Button("Duplicar", systemImage: "plus.square.on.square") {
                                    let destination = entry.path + ".copy"
                                    mutate { TakopiSandboxBridge.copy(fromPath: entry.path, toPath: destination) }
                                }
                                Button("Copiar", systemImage: "doc.on.doc") {
                                    selected = entry
                                    inputName = entry.path + ".copy"
                                    showCopy = true
                                }
                                Button("Mover", systemImage: "folder") {
                                    selected = entry
                                    inputName = entry.path
                                    showMove = true
                                }
                                Button("Exportar", systemImage: "square.and.arrow.up") { export(entry) }
                                Button("Renombrar", systemImage: "pencil.line") {
                                    selected = entry
                                    inputName = entry.name
                                    showRename = true
                                }
                                Button("Eliminar", systemImage: "trash", role: .destructive) {
                                    selected = entry
                                    showDelete = true
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Archivos del iPhone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cerrar") { dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        load()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(loading || operationRunning)
                    Menu {
                        Menu("Ordenar") {
                            Button("Nombre", systemImage: sortBy == 0 ? "checkmark" : "textformat") { sortBy = 0 }
                            Button("Modificados recientemente", systemImage: sortBy == 1 ? "checkmark" : "clock") { sortBy = 1 }
                            Button("Mayor tamaño", systemImage: sortBy == 2 ? "checkmark" : "arrow.down") { sortBy = 2 }
                        }
                        Button("Favorito actual", systemImage: "star") { toggleFavorite(path) }
                        Button("Ir a una ruta", systemImage: "arrow.turn.down.right") {
                            targetPath = path
                            showGoToPath = true
                        }
                        Button("Importar archivos", systemImage: "square.and.arrow.down") {
                            showImport = true
                        }
                        Button("Nueva carpeta", systemImage: "folder.badge.plus") {
                            inputName = ""
                            showNewFolder = true
                        }
                        Button("Acceso avanzado", systemImage: "gearshape") {
                            showSettings = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .fileImporter(isPresented: $showImport, allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { response in
                switch response {
                case .success(let urls):
                    importPickedFiles(urls)
                case .failure(let error):
                    notice = error.localizedDescription
                }
            }
            .searchable(text: $searchText, prompt: "Buscar archivos de esta carpeta")
            .task(id: path) {
                searchText = ""
                remember(path)
                load()
            }
            .alert("Nueva carpeta", isPresented: $showNewFolder) {
                TextField("Nombre", text: $inputName)
                Button("Crear") {
                    let target = (path as NSString).appendingPathComponent(inputName)
                    mutate { TakopiSandboxBridge.createFolder(atPath: target) }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Se creará únicamente si la ubicación admite escritura.")
            }
            .alert("Ir a una ruta", isPresented: $showGoToPath) {
                TextField("/private/var/mobile/...", text: $targetPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Abrir") {
                    let destination = (targetPath as NSString).standardizingPath
                    if pathWithinRoot(destination) { path = destination }
                    else { notice = "La ruta está fuera de las ubicaciones admitidas." }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Solo se admiten carpetas dentro de las ubicaciones compatibles.")
            }
            .alert("Renombrar", isPresented: $showRename) {
                TextField("Nuevo nombre", text: $inputName)
                Button("Renombrar") {
                    guard let item = selected else { return }
                    mutate { TakopiSandboxBridge.rename(atPath: item.path, toName: inputName) }
                }
                Button("Cancelar", role: .cancel) {}
            }
            .alert("Copiar a una ruta", isPresented: $showCopy) {
                TextField("Ruta completa", text: $inputName)
                Button("Copiar") {
                    guard let item = selected else { return }
                    mutate { TakopiSandboxBridge.copy(fromPath: item.path, toPath: inputName) }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("El destino debe estar en una ubicación compatible. No se sobrescriben archivos.")
            }
            .alert("Mover a una ruta", isPresented: $showMove) {
                TextField("Ruta completa del destino", text: $inputName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Mover") {
                    guard let item = selected else { return }
                    mutate { TakopiSandboxBridge.move(fromPath: item.path, toPath: inputName) }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("No reemplaza archivos existentes. Mover datos usados por otra app puede impedir que funcione.")
            }
            .confirmationDialog(
                "¿Eliminar el elemento seleccionado?",
                isPresented: $showDelete,
                titleVisibility: .visible
            ) {
                Button("Eliminar y guardar respaldo", role: .destructive) {
                    guard let item = selected else { return }
                    mutate { TakopiSandboxBridge.delete(atPath: item.path) }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Takopi primero intentará guardar una copia en sus documentos.")
            }
            .sheet(item: $editorTarget) { target in
                editor(for: target)
            }
            .sheet(item: $shareTarget) { target in
                TakopiSandboxShareSheet(url: target.url)
            }
            .sheet(item: $infoTarget) { target in
                NavigationStack {
                    List {
                        ForEach(fileInfo.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(fileInfo[index].key)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(fileInfo[index].value)
                                    .font(.subheadline)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .navigationTitle((target.path as NSString).lastPathComponent)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Cerrar") { infoTarget = nil }
                    }
                }
            }
            .sheet(item: $plistTarget) { target in
                plistSheet(target)
            }
            .sheet(item: $hexTarget) { target in
                NavigationStack {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            TextField("Posición: 0x0", text: $hexOffset)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.callout, design: .monospaced))
                            Button("Ir") { loadHex(target.path) }
                        }
                        HStack {
                            Button {
                                let previous = hexPosition >= 256 ? hexPosition - 256 : 0
                                hexOffset = "0x" + String(previous, radix: 16)
                                loadHex(target.path)
                            } label: {
                                Label("Anterior", systemImage: "chevron.left")
                            }
                            .disabled(hexPosition == 0)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: Int64(hexSize), countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                let next = hexPosition + 256
                                hexOffset = "0x" + String(next, radix: 16)
                                loadHex(target.path)
                            } label: {
                                Label("Siguiente", systemImage: "chevron.right")
                            }
                            .disabled(hexPosition >= hexSize || hexSize - hexPosition <= 256)
                        }
                        .font(.caption)
                        if let hexNotice {
                            Text(hexNotice)
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                        ScrollView([.horizontal, .vertical]) {
                            Text(hexText.isEmpty ? "Sin datos" : hexText)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                    }
                    .padding(16)
                    .navigationTitle("Hexadecimal")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Cerrar") { hexTarget = nil }
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack {
                    Form {
                        Section("worse_query") {
                            TextField("group.com.example.takopi", text: $appGroup)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Text("Opcional. Solo introduce un App Group dedicado a Takopi que esté incluido en la firma real. Nunca uses el grupo de SideStore o LiveContainer: el método original modifica temporalmente su carpeta Caches.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Section("hotd0g") {
                            Text("Se utiliza como alternativa cuando no hay un App Group compatible. En iOS 27 puede requerir un FileProvider válido y una firma correcta.")
                                .font(.footnote)
                        }
                        Section {
                            Text("Los archivos del sistema no se vuelven editables por instalar el motor: iOS todavía puede bloquearlos. Esta función es experimental.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Section {
                            DisclosureGroup("Créditos y licencias") {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Herramientas de exploración inspiradas en WQ Files, con código portátil reutilizado bajo GPL-3.0.")
                                    Link("WQ Files · kolbicz", destination: URL(string: "https://github.com/kolbicz/WQFiles")!)
                                    Link("worse_query · Taj C", destination: URL(string: "https://github.com/forcequitOS/worse_query")!)
                                    Link("hotd0g · Simon Münch", destination: URL(string: "https://github.com/lostfnm/hotd0g")!)
                                    Text("El código y los avisos legales completos están en COPYING.GPL-3.0 y docs/TAKOPI_SANDBOX_GPL.md.")
                                        .foregroundStyle(.secondary)
                                }
                                .font(.footnote)
                                .padding(.vertical, 4)
                            }
                        }
                    }
                    .navigationTitle("Acceso avanzado")
                    .toolbar {
                        Button("Listo") {
                            TakopiSandboxBridge.setDedicatedAppGroup(appGroup)
                            showSettings = false
                            load()
                        }
                    }
                }
            }
        }
    }

    private func importPickedFiles(_ urls: [URL]) {
        let destinationFolder = path
        operationRunning = true
        Task {
            var failures: [String] = []
            var importedCount = 0
            for url in urls {
                let opened = url.startAccessingSecurityScopedResource()
                let target = (destinationFolder as NSString).appendingPathComponent(url.lastPathComponent)
                let outcome = await Task.detached(priority: .userInitiated) {
                    TakopiSandboxBridge.copyImportedFile(from: url, toPath: target)
                }.value
                if opened { url.stopAccessingSecurityScopedResource() }
                if outcome["ok"] as? Bool == true {
                    importedCount += 1
                } else {
                    let reason = outcome["error"] as? String ?? "No se pudo importar."
                    failures.append(url.lastPathComponent + ": " + reason)
                }
            }
            operationRunning = false
            load()
            if !failures.isEmpty {
                notice = failures.prefix(3).joined(separator: "\n")
            } else if importedCount > 0 {
                backupNotice = "Archivos importados: \(importedCount)"
            }
        }
    }

    private func openSavedPath(_ savedPath: String) {
        Task {
            let result = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.info(atPath: savedPath)
            }.value
            if result["ok"] as? Bool == true {
                if result["directory"] as? Bool == true {
                    path = savedPath
                } else {
                    let file = Entry(path: savedPath,
                                     name: (savedPath as NSString).lastPathComponent,
                                     isDirectory: false, isSymbolicLink: false,
                                     size: 0, modified: 0)
                    openEditor(file)
                }
            } else {
                notice = result["error"] as? String ?? "El elemento ya no está disponible."
            }
        }
    }

    private func showInfo(_ entry: Entry) {
        let target = entry.path
        Task {
            let result = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.info(atPath: target)
            }.value
            guard result["ok"] as? Bool == true else {
                notice = result["error"] as? String ?? "No se pudo leer información."
                return
            }
            let bytes = (result["size"] as? NSNumber)?.int64Value ?? 0
            let created = (result["created"] as? NSNumber)?.doubleValue ?? 0
            let modified = (result["modified"] as? NSNumber)?.doubleValue ?? 0
            fileInfo = [
                ("Ruta", target),
                ("Tipo", (result["directory"] as? Bool == true) ? "Carpeta" : "Archivo"),
                ("Tamaño", ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)),
                ("Permisos", result["permissions"] as? String ?? "—"),
                ("Propietario", String((result["owner"] as? NSNumber)?.intValue ?? 0)),
                ("Grupo", String((result["group"] as? NSNumber)?.intValue ?? 0)),
                ("Inodo", String((result["inode"] as? NSNumber)?.uint64Value ?? 0)),
                ("Creado", created > 0 ? Date(timeIntervalSince1970: created).formatted(date: .abbreviated, time: .shortened) : "—"),
                ("Modificado", modified > 0 ? Date(timeIntervalSince1970: modified).formatted(date: .abbreviated, time: .shortened) : "—"),
                ("Escritura", (result["canWrite"] as? Bool == true) ? "Permitida" : "No disponible"),
                ("Acceso", result["method"] as? String ?? "iOS")
            ]
            infoTarget = EditorTarget(path: target)
        }
    }

    private func showPlist(_ entry: Entry) {
        let target = entry.path
        plistRows = []
        plistNotice = nil
        plistFormat = ""
        plistTruncated = false
        plistTarget = EditorTarget(path: target)
        Task {
            let result = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.readPlist(atPath: target)
            }.value
            guard plistTarget?.path == target else { return }
            if result["ok"] as? Bool == true {
                plistFormat = result["format"] as? String ?? ""
                plistTruncated = result["truncated"] as? Bool ?? false
                let rows = result["rows"] as? [[String: Any]] ?? []
                plistRows = rows.map { row in
                    (key: row["name"] as? String ?? "",
                     type: row["type"] as? String ?? "",
                     value: row["description"] as? String ?? "",
                     depth: min((row["depth"] as? NSNumber)?.intValue ?? 0, 10))
                }
            } else {
                plistNotice = result["error"] as? String ?? "No se pudo leer el archivo plist."
            }
        }
    }

    private func plistSheet(_ target: EditorTarget) -> some View {
        NavigationStack {
            List {
                if let plistNotice {
                    Label(plistNotice, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                }
                if !plistFormat.isEmpty {
                    Section {
                        LabeledContent("Formato", value: plistFormat)
                        Text("Vista de solo lectura. No cambia el archivo.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Claves y valores") {
                    ForEach(plistRows.indices, id: \.self) { index in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(plistRows[index].key)
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(plistRows[index].type)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if !plistRows[index].value.isEmpty {
                                Text(plistRows[index].value)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(.leading, CGFloat(plistRows[index].depth) * 12)
                    }
                    if plistTruncated {
                        Text("Se muestran como máximo 400 elementos.")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }
            }
            .navigationTitle((target.path as NSString).lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Cerrar") { plistTarget = nil }
            }
        }
    }

    private func showHex(_ entry: Entry) {
        hexText = ""
        hexNotice = nil
        hexPosition = 0
        hexSize = 0
        hexOffset = "0x0"
        hexTarget = EditorTarget(path: entry.path)
        loadHex(entry.path)
    }

    private func loadHex(_ target: String) {
        let offset = hexOffset
        Task {
            let result = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.readHex(atPath: target, offsetText: offset)
            }.value
            guard hexTarget?.path == target else { return }
            if result["ok"] as? Bool == true {
                hexNotice = nil
                hexText = result["text"] as? String ?? ""
                hexPosition = (result["offset"] as? NSNumber)?.uint64Value ?? 0
                hexSize = (result["size"] as? NSNumber)?.uint64Value ?? 0
            } else {
                hexNotice = result["error"] as? String ?? "No se pudo leer el archivo."
            }
        }
    }

    private func load() {
        let target = path
        loading = true
        notice = nil
        entries = []
        backupNotice = nil
        method = ""
        Task {
            let data = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.list(atPath: target)
            }.value
            guard target == path else { return }
            loading = false
            if data["ok"] as? Bool == true {
                entries = (data["items"] as? [[String: Any]] ?? []).compactMap { row in
                    guard let name = row["name"] as? String, let path = row["path"] as? String else { return nil }
                    return Entry(path: path, name: name,
                                 isDirectory: row["isDirectory"] as? Bool ?? false,
                                 isSymbolicLink: row["isSymbolicLink"] as? Bool ?? false,
                                 size: (row["size"] as? NSNumber)?.int64Value ?? 0,
                                 modified: (row["modified"] as? NSNumber)?.doubleValue ?? 0)
                }
                method = data["method"] as? String ?? "disponible"
                truncated = data["truncated"] as? Bool ?? false
            } else {
                notice = data["error"] as? String ?? "La ubicación no está disponible."
                method = "bloqueado"
            }
        }
    }

    private func mutate(_ action: @escaping () -> [String: Any]) {
        operationRunning = true
        Task {
            let response = await Task.detached(priority: .userInitiated) {
                action()
            }.value
            operationRunning = false
            if response["ok"] as? Bool == true {
                load()
                if let backup = response["backup"] as? String {
                    backupNotice = "Respaldo anterior: " + backup
                }
            } else {
                notice = response["error"] as? String ?? "No se pudo modificar el archivo."
            }
        }
    }

    private func openEditor(_ entry: Entry) {
        let current = entry.path
        Task {
            let data = await Task.detached(priority: .userInitiated) {
                TakopiSandboxBridge.readText(atPath: current)
            }.value
            if data["ok"] as? Bool == true {
                editorText = data["text"] as? String ?? ""
                editorOriginalText = editorText
                editorTarget = EditorTarget(path: current)
            } else {
                notice = data["error"] as? String ?? "No se pudo leer el archivo."
            }
        }
    }

    private func editor(for target: EditorTarget) -> some View {
        NavigationStack {
            TextEditor(text: $editorText)
                .font(.system(.body, design: .monospaced))
                .padding(10)
                .navigationTitle((target.path as NSString).lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cerrar") {
                            editorTarget = nil
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Guardar") {
                            let text = editorText
                            let destination = target.path
                            editorTarget = nil
                            mutate { TakopiSandboxBridge.writeText(text, toPath: destination) }
                        }
                        .disabled(editorText == editorOriginalText || operationRunning)
                    }
                }
        }
    }

    private func export(_ item: Entry) {
        Task {
            let result = await Task.detached(priority: .utility) {
                TakopiSandboxBridge.exportToTemporary(fromPath: item.path)
            }.value
            if result["ok"] as? Bool == true, let value = result["path"] as? String {
                shareTarget = ShareTarget(url: URL(fileURLWithPath: value))
            } else {
                notice = result["error"] as? String ?? "No se pudo exportar el elemento."
            }
        }
    }
}

private struct TakopiSandboxShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
