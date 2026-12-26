import MachO

/// The section of the binaries with the version and the commit. The release tool embeds it with `ld -sectcreate`
public let buildInfoSegment = "__TEXT"
public let buildInfoSection = "__aero_build"
private let buildInfo: [String] = {
    var size: UInt = 0
    guard let data = unsafe getsectiondata(#dsohandle.assumingMemoryBound(to: mach_header_64.self), buildInfoSegment, buildInfoSection, &size) else { return [] }
    return unsafe String(decoding: UnsafeBufferPointer(start: data, count: Int(size)), as: UTF8.self).split(separator: "\n").map(String.init)
}()

public let aeroSpaceAppVersion = buildInfo.getOrNil(atIndex: 0) ?? "0.0.0-SNAPSHOT"
public let gitHash = buildInfo.getOrNil(atIndex: 1) ?? "SNAPSHOT"
/// Of the binary that runs. The client and the server compare theirs
public let versionAndHash = "\(aeroSpaceAppVersion) \(gitHash)"
