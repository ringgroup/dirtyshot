import AppKit
import ScreenCaptureKit

@main
enum Tests {
    @MainActor static func main() throws {
        try checkAreaShortcut()
        let declined = NSError(domain: SCStreamErrorDomain, code: SCStreamError.Code.userDeclined.rawValue)
        precondition(CaptureAccess.wasDenied(declined))
        precondition(CaptureAccess.wasDenied(NSError(domain: "wrapper", code: 1,
                                                     userInfo: [NSUnderlyingErrorKey: declined])))
        precondition(!CaptureAccess.wasDenied(NSError(domain: "unrelated", code: declined.code)))
        precondition(!CaptureAccess.wasDenied(NSError(domain: SCStreamErrorDomain,
                                                      code: SCStreamError.Code.userStopped.rawValue)))
        print("PASS   capture permission help only for ScreenCaptureKit denials")

        // Use deterministic synthetic pixels. Tests never ask for screen access.
        func image(_ top: Int) throws -> CGImage {
            let count = 128 * 160
            var data = [UInt8]()
            for p in 0..<count {
                let x = p % 128
                let y = p / 128 + top
                let v = UInt8((x * y * 3 + y * 13 + x * 23) % 251)
                data.append(contentsOf: [v, v, v, 255])
            }
            let provider = CGDataProvider(data: Data(data) as CFData)!
            return CGImage(width: 128, height: 160, bitsPerComponent: 8, bitsPerPixel: 32,
                           bytesPerRow: 512, space: Pixels.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Pixels.info),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        var quick = RecordingPhase.starting
        precondition(!quick.requestStop())
        precondition(!quick.requestStop())
        precondition(quick.didStart())
        precondition(!quick.requestStop() && quick.finish())
        print("PASS   stop during startup is deferred and delivered once")

        var normal = RecordingPhase.starting
        precondition(!normal.didStart())
        precondition(normal.requestStop())
        precondition(!normal.requestStop())
        precondition(normal.finish())
        precondition(!normal.finish() && !normal.requestStop())
        print("PASS   double stop and duplicate recording callbacks")

        var failed = RecordingPhase.starting
        precondition(!failed.requestStop() && failed.finish())
        precondition(!failed.didStart() && !failed.requestStop() && !failed.finish())
        print("PASS   failed startup ignores late callbacks")

        let origin = try image(0)
        let first = try Pixels(origin)
        let next = try Pixels(image(37))
        var strip = Strip(first)
        let shift = try strip.add(next)
        precondition(shift == 37 && strip.result.height == 197)
        let last = try strip.add(next)
        precondition(last == 0 && strip.result.height == 197)
        let joined = try Pixels(strip.result.image())
        precondition(joined.bytes == first.bytes + next.bytes.suffix(37 * 512))
        print("PASS   37-row seam and duplicate suppression")

        var edits = Edits(image: origin)
        edits.marks.append(Mark(tool: .redact, color: .red, points: [CGPoint(x: 9, y: 8), CGPoint(x: 25, y: 24)]))
        edits.marks.append(Mark(tool: .crop, color: .white, points: [CGPoint(x: 6, y: 5), CGPoint(x: 116, y: 110)]))
        let out = try edits.output()
        let pixels = try Pixels(out)
        precondition(out.width == 110 && out.height == 105)
        func sample(_ x: Int, _ y: Int) -> [UInt8] {
            let index = (y * pixels.width + x) * 4
            return Array(pixels.bytes[index..<(index + 4)])
        }
        precondition(sample(3, 3) == [14, 15, 18, 255])
        precondition(sample(18, 18) == sample(3, 3))
        precondition(sample(19, 18) != sample(3, 3))
        precondition(sample(2, 3) != sample(3, 3))
        print("PASS   top-left crop and irreversible pixel replacement")
        let png = try out.png()
        let source = CGImageSourceCreateWithData(png as CFData, nil)!
        let reload = try Pixels(CGImageSourceCreateImageAtIndex(source, 0, nil)!)
        precondition(reload.bytes == pixels.bytes)
        print("PASS   flattened PNG round trip")

        var arrow = Edits(image: origin)
        arrow.marks = [Mark(tool: .arrow, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1),
                            points: [CGPoint(x: 12, y: 12), CGPoint(x: 80, y: 12)])]
        let marked = try Pixels(arrow.output())
        precondition(marked.bytes[(12 * 128 + 40) * 4] == 255)
        precondition(marked.bytes[(148 * 128 + 40) * 4] == first.bytes[(148 * 128 + 40) * 4])
        print("PASS   arrow coordinates")

        var recent = Recent()
        for idx in 0..<10 { recent.push(try image(idx)) }
        precondition(recent.images.count == 8)
        recent.forget(recent.images[0])
        precondition(recent.images.count == 7)
        recent.clear()
        precondition(recent.images.isEmpty)
        print("PASS   recent limit, forget and clear")
    }
}
