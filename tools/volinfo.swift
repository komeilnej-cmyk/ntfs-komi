import Foundation
import AppKit
for p in CommandLine.arguments.dropFirst() {
  let u = URL(fileURLWithPath: p)
  let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsEjectableKey, .volumeIsLocalKey, .volumeIsBrowsableKey, .volumeLocalizedFormatDescriptionKey, .volumeTypeNameKey, .volumeSupportsPersistentIDsKey]
  let v = try? u.resourceValues(forKeys: keys)
  print(p)
  print("  name:", v?.volumeName ?? "?", "| internal:", v?.volumeIsInternal as Any, "| removable:", v?.volumeIsRemovable as Any, "| ejectable:", v?.volumeIsEjectable as Any, "| local:", v?.volumeIsLocal as Any, "| browsable:", v?.volumeIsBrowsable as Any)
  print("  fs:", v?.volumeLocalizedFormatDescription ?? "?", "|", v?.volumeTypeName ?? "?")
  let img = NSWorkspace.shared.icon(forFile: p)
  let t = img.tiffRepresentation ?? Data()
  print("  icon tiff bytes:", t.count, "hash:", t.hashValue)
}
