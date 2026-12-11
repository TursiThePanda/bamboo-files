import Foundation
import IOSurface

final class Decoder: NSObject, DecoderProtocol {
    func hello(probePath: String, reply: @escaping (Int32, Bool) -> Void) {
        let fd = open(probePath, O_RDONLY)
        if fd >= 0 { close(fd) }
        reply(getpid(), fd < 0)
    }

    func readHead(of file: FileHandle, count: Int, reply: @escaping (Data?) -> Void) {
        reply(try? file.read(upToCount: min(count, 1 << 20)))
    }

    func makeSurface(width: Int, height: Int, reply: @escaping (IOSurface?) -> Void) {
        guard width > 0, height > 0, width <= 16384, height <= 16384,
              let s = IOSurface(properties: [
                .width: width, .height: height, .bytesPerElement: 4,
                .pixelFormat: 0x42475241 /* 'BGRA' */,
              ]) else { reply(nil); return }
        s.lock(options: [], seed: nil)
        memset(s.baseAddress, 0x7f, s.allocationSize)
        s.unlock(options: [], seed: nil)
        reply(s)
    }

    func crash() { abort() }
}

final class Delegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = NSXPCInterface(with: DecoderProtocol.self)
        c.exportedObject = Decoder()
        c.resume()
        return true
    }
}

let delegate = Delegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
listener.resume()
