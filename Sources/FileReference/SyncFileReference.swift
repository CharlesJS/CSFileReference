//
//  SyncFileReference.swift
//  CSFileReference
//
//  Created by Charles Srstka on 10/26/26.
//

public protocol SyncFileReference: FileReference {
    func getData(in range: Range<UInt64>) throws -> SyncBytes
    func getBytes(_ buffer: UnsafeMutableRawBufferPointer, in range: Range<UInt64>) throws -> Int
}

public extension SyncFileReference {
    func getBytes(_ buffer: UnsafeMutableRawBufferPointer, in range: Range<UInt64>) async throws -> Int {
        try {
            try self.getBytes(buffer, in: range)
        }()
    }

    func getData(in range: Range<UInt64>) async throws -> SyncBytes {
        try {
            try self.getData(in: range)
        }()
    }

    func getSlice(in range: Range<UInt64>) -> SyncFileReferenceSlice<Self> {
        SyncFileReferenceSlice(parent: self, range: range, isClosed: false)
    }

    func getData(at offset: some BinaryInteger, length: some BinaryInteger) throws -> SyncBytes {
        try self.getData(in: UInt64(offset)..<(UInt64(offset) + UInt64(length)))
    }

    func getData(in range: Range<UInt64>) throws -> SyncBytes {
        try SyncBytes(capacity: range.count) {
            try self.getBytes($0, in: range)
        }
    }
}
