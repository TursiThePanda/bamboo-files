import Foundation

/// As much of an SFTP server as the tests need, over stdin and stdout: files in memory. The names say what
/// goes wrong: "/full" fails at the end, "/cut" loses its last byte, "/mute" has no size, "/zero" says 0.
enum FakeSFTP {
    static let zeroText = Data(String(repeating: "read me to the end\n", count: 5000).utf8)

    static func run() -> Never {
        var files: [String: Data] = ["/zero": zeroText]
        func read(_ count: Int) -> Data {
            var out = Data()
            while out.count < count {
                guard let more = try? FileHandle.standardInput.read(upToCount: count - out.count), !more.isEmpty else { exit(0) }
                out.append(more)
            }
            return out
        }
        func number(_ d: Data) -> Int { d.reduce(0) { $0 << 8 | Int($1) } }
        func bytes(_ n: Int, _ width: Int) -> Data { Data((0..<width).reversed().map { UInt8(truncatingIfNeeded: n >> ($0 * 8)) }) }
        func text(_ d: Data) -> Data { bytes(d.count, 4) + d }
        func answer(_ type: UInt8, _ body: Data) {
            try? FileHandle.standardOutput.write(contentsOf: bytes(body.count + 1, 4) + Data([type]) + body)
        }
        while true {
            var body = read(number(read(4)))
            func take(_ n: Int) -> Data { let d = Data(body.prefix(n)); body = Data(body.dropFirst(n)); return d }
            func string() -> Data { take(number(take(4))) }
            let type = take(1)[0]
            if type == 1 { answer(2, bytes(3, 4)); continue }
            let id = take(4)
            func status(_ code: Int) { answer(101, id + bytes(code, 4) + text(Data("told so".utf8)) + text(Data())) }
            func size(_ name: String) {
                guard let file = files[name] else { return status(2) }
                if name == "/mute" { return answer(105, id + bytes(0, 4)) }
                answer(105, id + bytes(1, 4) + bytes(name == "/zero" ? 0 : name == "/cut" ? file.count - 1 : file.count, 8))
            }
            switch type {
            case 3:   // open; the handle is the name
                let name = string()
                let key = String(decoding: name, as: UTF8.self)
                if number(take(4)) & 0x10 != 0 { files[key] = Data() }
                if files[key] == nil { status(2) } else { answer(102, id + text(name)) }
            case 4: status(String(decoding: string(), as: UTF8.self) == "/full" ? 4 : 0)
            case 5:
                let file = files[String(decoding: string(), as: UTF8.self)] ?? Data()
                let at = number(take(8)), n = number(take(4))
                if at >= file.count { status(1) } else { answer(103, id + text(Data(file.dropFirst(at).prefix(n)))) }
            case 6:
                let key = String(decoding: string(), as: UTF8.self), at = number(take(8)), data = string()
                var file = files[key] ?? Data()
                if file.count < at + data.count { file.append(Data(count: at + data.count - file.count)) }
                file.replaceSubrange(at..<(at + data.count), with: data)
                files[key] = file
                status(0)
            case 7, 8, 17: size(String(decoding: string(), as: UTF8.self))
            case 16:
                let real = String(decoding: string(), as: UTF8.self) == "." ? "/home" : "home/relative"
                answer(104, id + bytes(1, 4) + text(Data(real.utf8)) + text(Data()) + bytes(0, 4))
            default: status(8)
            }
        }
    }
}
