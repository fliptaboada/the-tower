import Foundation
import Darwin

struct FilesFailure: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}

struct FilesEntry: Identifiable, Sendable {
  let path: String
  let name: String
  let directory: Bool
  let blocked: Bool
  var id: String { path }
}

struct FilesSnapshot: Sendable {
  let bytes: Data
  let device: dev_t
  let inode: ino_t
  let mode: mode_t
  let owner: uid_t
  let group: gid_t
  let modified: timespec
  let changed: timespec

  func matches(_ info: stat) -> Bool {
    device == info.st_dev && inode == info.st_ino && mode == info.st_mode && owner == info.st_uid && group == info.st_gid &&
      modified.tv_sec == info.st_mtimespec.tv_sec && modified.tv_nsec == info.st_mtimespec.tv_nsec &&
      changed.tv_sec == info.st_ctimespec.tv_sec && changed.tv_nsec == info.st_ctimespec.tv_nsec
  }

  func matches(_ other: FilesSnapshot) -> Bool {
    device == other.device && inode == other.inode && mode == other.mode && owner == other.owner && group == other.group &&
      modified.tv_sec == other.modified.tv_sec && modified.tv_nsec == other.modified.tv_nsec &&
      changed.tv_sec == other.changed.tv_sec && changed.tv_nsec == other.changed.tv_nsec && bytes == other.bytes
  }
}

/// Descriptor-relative access: no component below the checkout may be a symlink.
/// Limits apply before allocation, and again while reading growing files.
struct FilesDisk: Sendable {
  static let byteLimit = 2 * 1024 * 1024
  static let entryLimit = 10_000
  let root: String
  private let device: dev_t?
  private let inode: ino_t?

  init(root: String) {
    if let resolved = realpath(root, nil) {
      self.root = String(cString: resolved)
      free(resolved)
    } else { self.root = root }
    var info = stat()
    let valid = root.hasPrefix("/") && !root.utf8.contains(0) && lstat(self.root, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    device = valid ? info.st_dev : nil
    inode = valid ? info.st_ino : nil
  }

  func relative(_ path: String) throws -> [String] {
    guard path.hasPrefix("/"), !path.utf8.contains(0) else {
      throw FilesFailure("Choose an absolute path inside this checkout.")
    }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    guard !parts.contains(".."), !parts.contains(".") else {
      throw FilesFailure("Paths containing . or .. are not opened. Choose the file in the browser.")
    }
    guard path == root || path.hasPrefix(root == "/" ? "/" : root + "/") else {
      throw FilesFailure("This path is outside the worker’s checkout.")
    }
    return path.dropFirst(root == "/" ? 1 : root.count).split(separator: "/").map(String.init)
  }

  private func failure(_ action: String) -> FilesFailure {
    FilesFailure("\(action): \(String(cString: strerror(errno))). Check access and refresh the folder.")
  }

  func directory(_ path: String) throws -> Int32 {
    let components = try relative(path)
    var fd = Darwin.open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw failure("Couldn’t open checkout") }
    for component in root.split(separator: "/").map(String.init) {
      let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      Darwin.close(fd)
      guard next >= 0 else { throw failure("Couldn’t open checkout (symlinks are not followed)") }
      fd = next
    }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_dev == device, info.st_ino == inode else {
      Darwin.close(fd)
      throw FilesFailure("The checkout moved or was replaced. Reopen this worker’s files to use its current checkout.")
    }
    for component in components {
      let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
      Darwin.close(fd)
      guard next >= 0 else { throw failure("Couldn’t open folder (symlinks are not followed)") }
      fd = next
    }
    return fd
  }

  func list(_ path: String) throws -> [FilesEntry] {
    let fd = try directory(path)
    guard let stream = fdopendir(fd) else { Darwin.close(fd); throw failure("Couldn’t list folder") }
    defer { closedir(stream) }
    var entries: [FilesEntry] = []
    errno = 0
    while let pointer = readdir(stream) {
      let name = withUnsafePointer(to: &pointer.pointee.d_name) {
        $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
      }
      if name == "." || name == ".." { continue }
      guard entries.count < Self.entryLimit else {
        throw FilesFailure("This folder has more than 10,000 entries. Open a smaller folder by its path.")
      }
      var info = stat()
      guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure("Couldn’t inspect \(name)") }
      let kind = info.st_mode & S_IFMT
      entries.append(FilesEntry(path: (path as NSString).appendingPathComponent(name), name: name,
                                directory: kind == S_IFDIR, blocked: kind != S_IFREG && kind != S_IFDIR))
      errno = 0
    }
    guard errno == 0 else { throw failure("Couldn’t finish listing folder") }
    return entries.sorted {
      if $0.directory != $1.directory { return $0.directory }
      return $0.name.localizedStandardCompare($1.name) == .orderedAscending
    }
  }

  private func parent(_ path: String) throws -> (Int32, String) {
    guard let name = try relative(path).last else { throw FilesFailure("Choose a file, not the checkout folder.") }
    return (try directory((path as NSString).deletingLastPathComponent), name)
  }

  // A lightweight hint for the visible tab. Saving always rechecks the bytes too.
  func changed(_ path: String, since snapshot: FilesSnapshot) throws -> Bool {
    let (parent, name) = try parent(path)
    defer { Darwin.close(parent) }
    var info = stat()
    guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure("Couldn’t inspect the open file") }
    return !snapshot.matches(info)
  }

  func read(_ path: String) throws -> FilesSnapshot {
    let (parent, name) = try parent(path)
    defer { Darwin.close(parent) }
    return try read(parent: parent, name: name)
  }

  private func read(parent: Int32, name: String) throws -> FilesSnapshot {
    let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw failure("Couldn’t read file (symlinks are not followed)") }
    defer { Darwin.close(fd) }
    var before = stat()
    guard fstat(fd, &before) == 0 else { throw failure("Couldn’t inspect file") }
    guard before.st_mode & S_IFMT == S_IFREG else { throw FilesFailure("Only regular text files can be opened.") }
    guard before.st_size <= Self.byteLimit else { throw FilesFailure("This file exceeds the 2 MiB editor limit.") }
    var bytes = Data()
    var buffer = [UInt8](repeating: 0, count: 32_768)
    while true {
      let count = Darwin.read(fd, &buffer, buffer.count)
      if count < 0 && errno == EINTR { continue }
      guard count >= 0 else { throw failure("Couldn’t read file") }
      if count == 0 { break }
      guard bytes.count + count <= Self.byteLimit else { throw FilesFailure("This file exceeds the 2 MiB editor limit.") }
      bytes.append(contentsOf: buffer.prefix(count))
    }
    var after = stat()
    guard fstat(fd, &after) == 0 else { throw failure("Couldn’t inspect file") }
    guard before.st_size == after.st_size,
          before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
          before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec,
          before.st_ctimespec.tv_sec == after.st_ctimespec.tv_sec,
          before.st_ctimespec.tv_nsec == after.st_ctimespec.tv_nsec else {
      throw FilesFailure("The file changed while loading. Try Reload again.")
    }
    return FilesSnapshot(bytes: bytes, device: after.st_dev, inode: after.st_ino, mode: after.st_mode, owner: after.st_uid, group: after.st_gid,
                         modified: after.st_mtimespec, changed: after.st_ctimespec)
  }

  /// Atomic replacement after an optimistic content + identity check. The original is
  /// untouched on preparation failure; permissions are copied before the rename.
  func save(_ path: String, bytes: Data, expected: FilesSnapshot) throws -> FilesSnapshot {
    guard bytes.count <= Self.byteLimit else { throw FilesFailure("The edited file exceeds the 2 MiB limit. Shorten it before saving.") }
    let (parent, name) = try parent(path)
    defer { Darwin.close(parent) }
    guard expected.matches(try read(parent: parent, name: name)) else {
      throw FilesFailure("The file changed on disk. Your edits are safe here. Copy them before Reload, then merge the changes.")
    }
    // Respect an explicitly read-only file even if replacing it in its directory is allowed.
    guard expected.mode & 0o222 != 0 else { throw FilesFailure("This file is read-only. Change its permissions outside the editor first.") }
    let temporary = ".tower-edit-\(UUID().uuidString)"
    let fd = openat(parent, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw failure("Couldn’t prepare save") }
    defer { Darwin.close(fd); unlinkat(parent, temporary, 0) }
    try bytes.withUnsafeBytes { raw in
      var offset = 0
      while offset < raw.count {
        let written = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
        if written < 0 && errno == EINTR { continue }
        guard written > 0 else { throw failure("Couldn’t write file") }
        offset += written
      }
    }
    let source = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard source >= 0 else { throw failure("Couldn’t preserve file permissions") }
    defer { Darwin.close(source) }
    guard fchown(fd, expected.owner, expected.group) == 0,
          fcopyfile(source, fd, nil, copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0,
          fchmod(fd, expected.mode & 0o7777) == 0, fsync(fd) == 0 else {
      throw failure("Couldn’t preserve file metadata and finish save")
    }
    let currentParent = try directory((path as NSString).deletingLastPathComponent)
    defer { Darwin.close(currentParent) }
    var held = stat()
    var current = stat()
    guard fstat(parent, &held) == 0, fstat(currentParent, &current) == 0,
          held.st_dev == current.st_dev, held.st_ino == current.st_ino else {
      throw FilesFailure("The enclosing folder moved during save. Nothing was overwritten; refresh the folder.")
    }
    guard expected.matches(try read(parent: parent, name: name)) else {
      throw FilesFailure("The file changed during save. Nothing was overwritten; copy your edits before Reload.")
    }
    guard renameat(parent, temporary, parent, name) == 0 else { throw failure("Couldn’t replace file") }
    var saved = stat()
    guard fstat(fd, &saved) == 0 else { throw failure("Saved, but couldn’t inspect the saved file; reload before editing further") }
    return FilesSnapshot(bytes: bytes, device: saved.st_dev, inode: saved.st_ino, mode: saved.st_mode,
                         owner: saved.st_uid, group: saved.st_gid, modified: saved.st_mtimespec, changed: saved.st_ctimespec)
  }
}

struct FilesText {
  let text: String
  let newline: String
  let bom: Bool

  init(_ bytes: Data) throws {
    bom = bytes.starts(with: [0xEF, 0xBB, 0xBF])
    let content = bom ? bytes.dropFirst(3) : bytes[...]
    guard let decoded = String(data: content, encoding: .utf8),
          !decoded.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) || $0.value == 127 }) else {
      throw FilesFailure("This is binary or non-UTF-8 content. Open it in an appropriate external editor.")
    }
    let withoutPairs = decoded.replacingOccurrences(of: "\r\n", with: "")
    let kinds = [decoded.contains("\r\n"), withoutPairs.contains("\n"), withoutPairs.contains("\r")]
    guard kinds.filter({ $0 }).count <= 1 else {
      throw FilesFailure("This file mixes line endings. Use an external editor to preserve or normalize them explicitly.")
    }
    newline = kinds[0] ? "\r\n" : kinds[2] ? "\r" : "\n"
    text = decoded.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
  }

  func encode(_ edited: String) throws -> Data {
    guard !edited.unicodeScalars.contains(where: { $0.value < 32 && ![9, 10, 13].contains($0.value) || $0.value == 127 }) else {
      throw FilesFailure("The edit contains binary control characters. Remove them before saving.")
    }
    let normalized = edited.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    var result = Data()
    if bom { result.append(contentsOf: [0xEF, 0xBB, 0xBF]) }
    result.append(contentsOf: normalized.replacingOccurrences(of: "\n", with: newline).utf8)
    return result
  }
}
