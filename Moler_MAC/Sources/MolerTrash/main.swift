import Darwin
import Foundation

// Tiny native transport for Mole's recoverable delete. The caller rechecks
// policy and the snapshot before launching it. No shell/Finder automation.
func fail(_ reason: String) -> Never {
    FileHandle.standardError.write(Data("Moler: \(reason)\n".utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 4, getuid() != 0 else { fail("Invalid Trash request.") }
let path = arguments[1]
let first = arguments[2].split(separator: ":").map(String.init)
let parent = arguments[3].split(separator: ":").map(String.init)
guard path.hasPrefix("/"), first.count == 7, parent.count == 3 else { fail("Invalid snapshot.") }

let url = URL(fileURLWithPath: path)
let folder = url.deletingLastPathComponent().path
guard let physical = realpath(folder, nil) else { fail("Folder is unavailable.") }
let physicalPath = String(cString: physical)
free(physical)
var directory = stat()
var leaf = stat()
var home = stat()
guard lstat(folder, &directory) == 0, lstat(path, &leaf) == 0,
      stat(FileManager.default.homeDirectoryForCurrentUser.path, &home) == 0,
      directory.st_mode & S_IFMT == S_IFDIR, leaf.st_mode & S_IFMT == S_IFREG,
      physicalPath == folder,
      leaf.st_dev == home.st_dev, directory.st_dev == leaf.st_dev,
      [String(directory.st_dev), String(directory.st_ino), String(directory.st_uid)] == parent,
      leaf.st_uid == getuid(), leaf.st_nlink == 1,
      [String(leaf.st_dev), String(leaf.st_ino), String(leaf.st_uid),
       String(leaf.st_nlink), String(leaf.st_size)] == Array(first.prefix(5))
else { fail("File, folder or volume identity changed.") }

func matches(_ actual: timespec, _ recorded: String) -> Bool {
    let fields = recorded.split(separator: ".")
    guard fields.count == 2, fields[1].count == 9 else { return false }
    return Int(fields[0]) == actual.tv_sec && Int(fields[1]) == actual.tv_nsec
}

guard matches(leaf.st_mtimespec, first[5]), matches(leaf.st_ctimespec, first[6])
else { fail("File timestamps changed.") }

do {
    var recovered: NSURL?
    try FileManager.default.trashItem(at: url, resultingItemURL: &recovered)
    guard let destination = recovered?.path else { fail("Trash did not return a destination.") }
    var moved = stat()
    guard lstat(destination, &moved) == 0, moved.st_dev == leaf.st_dev, moved.st_ino == leaf.st_ino
    else { fail("Trash destination could not be verified.") }
} catch {
    let error = error as NSError
    fail("macOS Trash returned \(error.domain) (\(error.code)).")
}
