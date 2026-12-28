import AppKit
import Vision

enum ShotError: LocalizedError {
    case fail(String)
    var errorDescription: String? {
        switch self { case .fail(let message): return message }
    }
}

struct Pixels {
    let width: Int
    private(set) var height: Int
    var bytes: [UInt8]
    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    static let maxPixels = 48_000_000

    init(_ image: CGImage) throws {
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= Self.maxPixels / h else {
            throw ShotError.fail("This image exceeds the 48 megapixel editing limit.")
        }
        width = w
        height = h
        bytes = Array(repeating: 0, count: w * h * 4)
        try bytes.withUnsafeMutableBytes { data in
            guard let ctx = CGContext(data: data.baseAddress, width: w, height: h,
                                      bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: Self.colorSpace, bitmapInfo: Self.info) else {
                throw ShotError.fail("Unable to allocate an image buffer.")
            }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    func image() throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                                  bitsPerPixel: 32, bytesPerRow: width * 4, space: Self.colorSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: Self.info), provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw ShotError.fail("Unable to render the image.")
        }
        return image
    }

    mutating func cover(_ rect: CGRect) throws {
        let area = rect.standardized.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !area.isEmpty else { throw ShotError.fail("Select a region inside the image.") }
        let count = bytes.count
        let success = bytes.withUnsafeMutableBufferPointer {
            ds_cover($0.baseAddress, count, width * 4, Int(area.minX), Int(area.minY),
                     Int(area.width), Int(area.height))
        }
        guard success else { throw ShotError.fail("Unable to cover that area.") }
    }

    func offset(to next: Pixels) -> Int {
        guard width == next.width, height == next.height else { return -1 }
        return bytes.withUnsafeBufferPointer { a in
            next.bytes.withUnsafeBufferPointer { b in
                Int(ds_scroll_delta(a.baseAddress, b.baseAddress, a.count, width, height))
            }
        }
    }

    mutating func append(rows: Int, from frame: Pixels) throws {
        guard width == frame.width, rows > 0, rows < frame.height,
              height + rows <= min(32_000, Self.maxPixels / width) else {
            throw ShotError.fail("Scroll limit reached. Your last complete image is ready.")
        }
        bytes.append(contentsOf: frame.bytes.suffix(rows * width * 4))
        height += rows
    }
}

struct Strip {
    private(set) var result: Pixels
    private var last: Pixels

    init(_ frame: Pixels) { result = frame; last = frame }

    mutating func add(_ next: Pixels) throws -> Int {
        let rows = last.offset(to: next)
        if rows > 0 {
            try result.append(rows: rows, from: next)
            last = next
        }
        return rows
    }
}

extension CGImage {
    var dimensions: CGSize { CGSize(width: width, height: height) }
    var cocoa: NSImage { NSImage(cgImage: self, size: dimensions) }

    func png() throws -> Data {
        guard let data = NSBitmapImageRep(cgImage: self).representation(using: .png, properties: [:])
        else { throw ShotError.fail("Unable to encode this PNG.") }
        return data
    }

    func text() throws -> String {
        let recognize = VNRecognizeTextRequest()
        recognize.recognitionLevel = .accurate
        recognize.automaticallyDetectsLanguage = true
        let codes = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: self, options: [:])
        try handler.perform([recognize, codes])
        let lines = (recognize.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        let barcodes = (codes.results ?? []).compactMap { $0.payloadStringValue }
        let result = (lines + barcodes).joined(separator: "\n")
        if result.isEmpty { throw ShotError.fail("No text or codes found. Try a closer crop.") }
        return result
    }
}

struct Recent {
    private(set) var images: [CGImage] = []
    private let maxBytes = 160 * 1024 * 1024
    mutating func push(_ image: CGImage) {
        images.insert(image, at: 0)
        while images.count > 1 && (images.count > 8 || images.reduce(0, { $0 + $1.bytesPerRow * $1.height }) > maxBytes) {
            images.removeLast()
        }
    }
    mutating func forget(_ image: CGImage) { images.removeAll { $0 === image } }
    mutating func clear() { images.removeAll() }
}
