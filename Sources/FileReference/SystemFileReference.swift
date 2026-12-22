//
//  FileReference.swift
//  CSFileReference
//
//  Created by Charles Srstka on 11/28/24.
//

import CSErrors
import SyncPolyfill

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

#if Foundation
#if canImport(FoundationEssentials)
import FoundationEssentials
#else
import Foundation
#endif
#endif

#if canImport(SystemPackage)
import SystemPackage
#else
import System
#endif

public final class SystemFileReference: SyncFileReference {
    private let mutex: Mutex<(fd: FileDescriptor, isClosed: Bool)>
    private let closeWhenDone: Bool
    public let size: UInt64

    public convenience init(path: FilePath) throws {
        try self.init(fileDescriptor: try FileDescriptor.open(path, .readOnly), closeWhenDone: true)
    }

    public init(fileDescriptor: FileDescriptor, closeWhenDone: Bool) throws {
        self.mutex = Mutex((fd: fileDescriptor, isClosed: false))
        self.closeWhenDone = closeWhenDone

        self.size = try Self.getSize(fileDescriptor: fileDescriptor)
    }

    private static func getSize(fileDescriptor: FileDescriptor) throws -> UInt64 {
        let (size, isDevice) = try {
            // There is apparently no macro to select on SDK version, but DiskImageKit is 27+ only, so
            // use it as a stand-in for the SDK being 27 or later.
            // TODO: Eventually remove the legacy path here
#if !canImport(Darwin) || canImport(DiskImageKit)
            if #available(anyAppleOS 27.0, *) {
                let stat = try fileDescriptor.stat()

                return (Int64(stat.size), [.blockSpecial, .characterSpecial].contains(stat.mode.type))
            }
#endif

            let stat = try callPOSIXFunction(expect: .zero) { fstat(fileDescriptor.rawValue, $0) }

            return (Int64(stat.st_size), [S_IFBLK, S_IFCHR].contains { $0 & stat.st_mode != 0 })
        }()

        if isDevice {
#if canImport(Darwin)
            do {
                let blockSize: UInt32 = try callPOSIXFunction(expect: .nonNegative) {
                    ioctl(fileDescriptor.rawValue, 0x40046418, $0)
                }

                let blockCount: UInt64 = try callPOSIXFunction(expect: .nonNegative) {
                       ioctl(fileDescriptor.rawValue, 0x40086419, $0)
                }

                return UInt64(blockSize) * blockCount
            } catch {}
#else
            let oldOffset = try fileDescriptor.seek(offset: 0, from: .current)
            defer { _ = try? fileDescriptor.seek(offset: oldOffset, from: .start) }

            let offset = try fileDescriptor.seek(offset: 0, from: .end)
            guard offset >= 0 else { throw Errno.outOfRange }

            return UInt64(offset)
#endif
        }

        guard size >= 0 else { throw Errno.outOfRange }
        return UInt64(size)
    }

#if Foundation
    public convenience init(url: URL) throws {
        guard url.isFileURL else {
#if canImport(Darwin)
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey : url])
#else
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: ["NSURL" : url])
#endif
        }

        guard #available(macOS 13.0, iOS 16.0, macCatalyst 16.0, tvOS 16.0, watchOS 9.0, visionOS 1.0, *) else {
            try self.init(path: FilePath(url.path))
            return
        }

        try self.init(path: FilePath(url.path(percentEncoded: false)))
    }
#endif

    deinit {
        if self.closeWhenDone {
            self.mutex.withLock {
                if !$0.isClosed {
                    try? $0.fd.close()
                }
            }
        }
    }

    public func getBytes(_ buffer: UnsafeMutableRawBufferPointer, in range: Range<UInt64>) throws -> Int {
        return try self.mutex.withLock {
            if $0.isClosed { throw FileReferenceError.closed }

            return try $0.fd.read(
                fromAbsoluteOffset: Int64(range.lowerBound),
                into: UnsafeMutableRawBufferPointer(rebasing: buffer.prefix(range.count))
            )
        }
    }

    public func close() throws {
        try self.mutex.withLock {
            if $0.isClosed { return }
            defer { $0.isClosed = true }

            try $0.fd.close()
        }
    }

    public func withFileDescriptorAccess<R>(_ closure: (FileDescriptor) throws -> R) rethrows -> R {
        try self.mutex.withLock {
            try closure($0.fd)
        }
    }

    public func withFileDescriptorAccessIfAvailable<R>(_ closure: (FileDescriptor) throws -> R) rethrows -> R? {
        try self.withFileDescriptorAccess(closure)
    }
}
