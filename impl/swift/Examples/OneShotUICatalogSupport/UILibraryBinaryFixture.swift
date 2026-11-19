import StingRender
import Foundation
import OneShotUI

/// Exact synthetic examples/binary.ts at83a885a. No file parsing/execution.
public enum UILibraryBinaryFixture {
    private static let functions = [
        "_start", "main", "parse_args", "open_input", "read_header", "check_magic", "inflate_block",
        "huffman_build", "crc32_update", "adler32", "decode_table", "write_output", "log_error",
        "log_info", "xmalloc", "xrealloc", "cleanup", "usage", "version", "section_lookup",
        "symbol_find", "hash_string", "map_file", "unmap_file", "verify_checksum",
    ]
    private static let strings = [
        "usage: unpack [-v] [-o out] <file>", "unpack 2.4.1 (synthetic sample)",
        "error: cannot open %s: %s", "error: bad magic 0x%08x",
        "warning: checksum mismatch at offset 0x%lx", "inflating block %u (%zu bytes)",
        "/usr/share/unpack/tables.dat", "/etc/unpack.conf", "HOME", "UNPACK_DEBUG", "out of memory",
        "invalid code lengths set", "too many length or distance symbols",
        "incomplete dynamic bit lengths tree", "wrote %zu bytes to %s", "GCC: (GNU) 13.2.0",
        "GLIBC_2.34", "libc.so.6", "ld-linux-x86-64.so.2", "Copyright (c) 2026 Example Authors",
        "stream end", "need dictionary", "file error", "data error", "insufficient memory",
        "buffer error",
    ]
    private static let sectionNames = [
        "", ".text", ".rodata", ".eh_frame", ".data", ".lzdata", ".symtab", ".strtab", ".shstrtab",
    ]
    public static let caption =
        "Look inside a file: a Hilbert-curve byte map, an entropy strip with section bands and high-entropy regions, and a hex editor with a data inspector, all sharing one cursor. Click a hot spot to jump the hex editor there."
    public static let base = 0x400000, size = 0xB000
    public static let sections: [UIBinarySection] = [
        (".text", 0x1000, 0x3000), (".rodata", 0x4000, 0x1800), (".eh_frame", 0x5800, 0x800),
        (".data", 0x6000, 0x1000), (".lzdata", 0x7000, 0x2000), (".symtab", 0x9000, 0x1200),
        (".strtab", 0xA200, 0x800), (".shstrtab", 0xAA00, 0x100),
    ].map { .init($0.0, offset: $0.1, size: $0.2, virtualAddress: UInt64(base + $0.1)) }
    private struct Random {
        var x: UInt32
        init(_ seed: UInt32) { x = seed == 0 ? 1 : seed }
        mutating func next() -> UInt32 {
            x ^= x << 13
            x ^= x >> 17
            x ^= x << 5
            return x
        }
    }
    public static let small: UIBinaryBuffer = makeSmall()
    private static func makeSmall() -> UIBinaryBuffer {
        var b = [UInt8](repeating: 0, count: size), random = Random(0x5eed)
        func put(_ o: Int, _ values: [UInt8]) {
            guard o >= 0, o + values.count <= b.count else { return }
            b.replaceSubrange(o..<o + values.count, with: values)
        }
        func u16(_ o: Int, _ value: Int) {
            put(o, [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)])
        }
        func u32(_ o: Int, _ value: UInt32) {
            put(o, (0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        }
        func u64(_ o: Int, _ value: Int) {
            let value = UInt64(value)
            put(o, (0..<8).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        }
        @discardableResult func ascii(_ o: Int, _ text: String) -> Int {
            let values = text.utf16.map { UInt8($0 & 127) }
            put(o, values)
            return o + values.count
        }
        put(0, [0x7f, 0x45, 0x4c, 0x46, 2, 1, 1, 0])
        u16(16, 2)
        u16(18, 0x3e)
        u32(20, 1)
        u64(24, base + 0x1000)
        u64(32, 64)
        u64(40, 0xab00)
        u32(48, 0)
        u16(52, 64)
        u16(54, 56)
        u16(56, 2)
        u16(58, 64)
        u16(60, sectionNames.count + 1)
        u16(62, sectionNames.count)
        for p in 0..<2 {
            let o = 64 + p * 56
            u32(o, 1)
            u32(o + 4, p == 1 ? 6 : 5)
            u64(o + 8, p == 1 ? 0x6000 : 0)
            u64(o + 16, base + (p == 1 ? 0x6000 : 0))
            u64(o + 24, base + (p == 1 ? 0x6000 : 0))
            u64(o + 32, p == 1 ? 0x3000 : 0x6000)
            u64(o + 40, p == 1 ? 0x3000 : 0x6000)
            u64(o + 48, 0x1000)
        }
        ascii(0x200, "GNU\0")
        u32(0x1f0, 4)
        u32(0x1f4, 16)
        u32(0x1f8, 3)
        let ops: [[UInt8]] = [
            [0x48, 0x8b, 0x45, 0xf8], [0x48, 0x89, 0x7d, 0xe8], [0x8b, 0x45, 0xfc], [0x89, 0xc7],
            [0x48, 0x8d, 0x3d], [0x31, 0xc0], [0x48, 0x83, 0xc4, 0x10], [0x85, 0xc0], [0x74],
            [0x75], [0x0f, 0xb6, 0x00], [0x48, 0x01, 0xd0], [0x83, 0x7d, 0xfc, 0x00],
            [0xc1, 0xe8, 0x08],
        ]
        var o = 0x1000
        while o < 0x4000 - 64 {
            var fn: [UInt8] = [
                0xf3, 0x0f, 0x1e, 0xfa, 0x55, 0x48, 0x89, 0xe5, 0x48, 0x83, 0xec,
                UInt8((random.next() & 7) * 8 + 16),
            ]
            let n = 12 + Int(random.next() % 48)
            for _ in 0..<n {
                let pick = random.next() % 10
                if pick < 2 {
                    let rel = Int(random.next() % 0x2000) - 0x1000
                    fn += [
                        0xe8, UInt8(truncatingIfNeeded: rel), UInt8(truncatingIfNeeded: rel >> 8),
                        rel < 0 ? 255 : 0, rel < 0 ? 255 : 0,
                    ]
                } else if pick < 3 {
                    fn += [
                        0x48, 0x8d, 0x05, UInt8(random.next() & 255), UInt8(random.next() & 63), 0,
                        0,
                    ]
                } else {
                    let op = ops[Int(random.next() % UInt32(ops.count))]
                    fn += op
                    if op.count < 3 || (op[0] == 0x48 && op[2] == 0x3d) {
                        fn.append(UInt8(random.next() & 255))
                    }
                }
            }
            fn += [0xc9, 0xc3]
            while fn.count % 16 != 0 { fn.append(0xcc) }
            if o + fn.count > 0x4000 { break }
            put(o, fn)
            o += fn.count
        }
        while o < 0x4000 {
            b[o] = 0xcc
            o += 1
        }
        o = 0x4000
        for _ in 0..<3 {
            for text in strings {
                o = ascii(o, text) + 1
                if random.next() % 3 == 0 { o = (o + 7) & ~7 }
            }
        }
        let wide = Array("Synthetic sample - not a real program".utf16)
        for i in wide.indices {
            b[o + i * 2] = UInt8(wide[i])
            b[o + i * 2 + 1] = 0
        }
        o = (o + wide.count * 2 + 2 + 15) & ~15
        var i = 0
        while o + 8 <= 0x5800 && i < 160 {
            let value = floor(sin(Double(i) / 10) * 1e4 + 0.5) / 1e4, bits = value.bitPattern
            put(o, (0..<8).map { UInt8(truncatingIfNeeded: bits >> (8 * $0)) })
            i += 1
            o += 8
        }
        i = 0  // The source lookup-table for loop starts a new index after its double table.
        while o + 4 <= 0x5800 {
            u32(o, UInt32((UInt64(i) * 0x9e3779b1) & 0xffff))
            i += 1
            o += 4
        }
        o = 0x5800
        u32(o, 20)
        u32(o + 4, 0)
        put(o + 8, [1, 0x7a, 0x52, 0, 1, 0x78, 0x10, 1, 0x1b, 0x0c, 7, 8, 0x90, 1, 0, 0])
        o += 24
        i = 0
        while o + 32 <= 0x6000 {
            u32(o, 28)
            u32(o + 4, UInt32(o + 4 - 0x5800))
            u32(o + 8, UInt32(truncatingIfNeeded: 0x1000 + i * 0x60 - o))
            u32(o + 12, 0x40 + random.next() % 0x80)
            put(
                o + 16,
                [
                    0, 0x41, 0x0e, 0x10, 0x86, 2, 0x43, 0x0d, 6, 2,
                    UInt8(0x4a + (random.next() & 7)), 0x0c, 7, 8, 0, 0,
                ])
            o += 32
            i += 1
        }
        for o in stride(from: 0x6000, to: 0x7000, by: 8) {
            let k = random.next() % 8
            if k < 3 {
                u64(o, base + 0x4000 + Int((random.next() % 0x1800) & ~7))
            } else if k < 4 {
                u64(o, base + 0x1000 + Int((random.next() % 0x3000) & ~15))
            } else if k < 5 {
                u32(o, random.next() % 1000)
            }
        }
        ascii(0x7000, "LZPK")
        u32(0x7004, 0x2000 - 16)
        u32(0x7008, 0x7a3c19e5)
        u32(0x700c, 0x10004)
        var noise = Random(0xc0ffee)
        for o in 0x7010..<0x9000 { b[o] = UInt8(noise.next() & 255) }
        var strOffsets: [Int] = []
        o = 0xa201
        for name in functions + [
            "unpack.c", "inflate.c", "crc32.c", "tables.c", "__libc_start_main@GLIBC_2.34",
            "memcpy@GLIBC_2.14", "fopen@GLIBC_2.2.5", "_IO_stdin_used", "__bss_start", "_edata",
            "_end",
        ] {
            strOffsets.append(o - 0xa200)
            o = ascii(o, name) + 1
        }
        o = 0x9000 + 24
        i = 0
        while o + 24 <= 0xa200 {
            let k = i % strOffsets.count, isFunction = k < functions.count
            u32(o, UInt32(strOffsets[k]))
            b[o + 4] = isFunction ? 0x12 : 0x11
            b[o + 5] = 0
            u16(o + 6, isFunction ? 1 : 4)
            u64(o + 8, base + (isFunction ? 0x1000 + k * 0x1e0 : 0x6000 + k * 8))
            u64(o + 16, isFunction ? 0x40 + Int(random.next() % 0x200) : 8)
            if i > strOffsets.count * 3 { break }
            i += 1
            o += 24
        }
        var names: [Int] = []
        o = 0xaa00
        for name in sectionNames {
            names.append(o - 0xaa00)
            o = ascii(o, name) + 1
        }
        for (i, name) in sectionNames.enumerated() {
            guard let section = sections.first(where: { $0.name == name }) else { continue }
            let h = 0xab00 + i * 64
            u32(h, UInt32(names[i]))
            u32(h + 4, name == ".symtab" ? 2 : name.hasSuffix("strtab") ? 3 : 1)
            u64(h + 8, name == ".text" ? 6 : name == ".data" || name == ".lzdata" ? 3 : 2)
            u64(h + 16, Int(section.virtualAddress ?? 0))
            u64(h + 24, section.offset)
            u64(h + 32, section.size)
            u64(h + 48, name == ".text" ? 16 : 8)
            u64(h + 56, name == ".symtab" ? 24 : 0)
        }
        return UIBinaryBuffer(b)
    }
    /// Explicit preparation only. No eager large allocation in init/measure/draw.
    public static func large(megabytes: Double = 100, shouldContinue: (() -> Bool)? = nil) -> (
        buffer: UIBinaryBuffer, sections: [UIBinarySection]
    )? {
        guard megabytes.isFinite, megabytes > 0, megabytes <= 1024, shouldContinue?() != false
        else { return nil }
        let size = max(1, Int(floor(megabytes * 1024 * 1024 + 0.5))), baseBytes = small.data
        var output = Data(repeating: 0, count: size), noise = Random(0xb16)
        output.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self)
            baseBytes.withUnsafeBytes { source in
                let source = source.bindMemory(to: UInt8.self)
                var o = 0, copy = 0
                while o < size {
                    if shouldContinue?() == false { return }
                    let count = min(source.count, size - o)
                    out.baseAddress!.advanced(by: o).update(from: source.baseAddress!, count: count)
                    if copy % 3 == 1 {
                        let a = o + 0x7010, z = min(size, o + 0x9000)
                        if a < z { for i in a..<z { out[i] = UInt8(noise.next() & 255) } }
                    } else if copy % 3 == 2 {
                        let a = o + 0x7000, z = min(size, o + 0x9000)
                        if a < z {
                            out.baseAddress!.advanced(by: a).initialize(repeating: 0, count: z - a)
                        }
                    }
                    o += source.count
                    copy += 1
                }
            }
        }
        guard shouldContinue?() != false else { return nil }
        let chunk = max(Self.size, Int(ceil(Double(size) / 8 / Double(Self.size))) * Self.size),
            sections = stride(from: 0, to: size, by: chunk).enumerated().map {
                UIBinarySection(
                    ".seg\($0.offset)", offset: $0.element, size: min(chunk, size - $0.element),
                    virtualAddress: UInt64(base + $0.element))
            }
        return (UIBinaryBuffer(output), sections)
    }
    /// Off-UI-actor recipe entry point. Both the source windows and centered map
    /// metrics are prepared before returning, with cooperative cancellation.
    public static func preparedLarge(megabytes: Double = 100, shouldContinue: (() -> Bool)? = nil)
        -> UIBinaryView?
    {
        guard let result = large(megabytes: megabytes, shouldContinue: shouldContinue),
            shouldContinue?() != false
        else { return nil }
        let windows = UIBinaryAlgorithms.entropyWindows(
            result.buffer, shouldContinue: shouldContinue)
        guard shouldContinue?() != false else { return nil }
        var model = UIBinaryView(
            buffer: result.buffer, sections: result.sections, defaultCursor: 0,
            preparedEntropy: windows)
        guard model.prepareSourceMetrics(shouldContinue: shouldContinue), shouldContinue?() != false
        else { return nil }
        return model
    }

}
