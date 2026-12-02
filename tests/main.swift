import Foundation
import AppKit

// Standalone regression checks for the resource validator.
// No app bundle, GUI, EFI mount or network is needed: run `./run_tests.sh`.

var passed = 0
var failed: [String] = []

func check(_ name: String, _ condition: Bool, _ detail: String = "") {
    if condition {
        passed += 1
        print("  PASS  \(name)")
    } else {
        failed.append(name + (detail.isEmpty ? "" : " — \(detail)"))
        print("  FAIL  \(name)\(detail.isEmpty ? "" : " — \(detail)")")
    }
}

let fm = FileManager.default
let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("oc-validator-tests-" + UUID().uuidString, isDirectory: true)
try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmp) }

func pngData(_ w: Int, _ h: Int) -> Data {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                     pixelsWide: w, pixelsHigh: h,
                                     bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false,
                                     colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else {
        fatalError("无法创建测试位图")
    }
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("无法编码测试 PNG")
    }
    return png
}

func writeICNS(_ name: String, w1: Int, h1: Int, w2: Int, h2: Int) -> URL {
    let url = tmp.appendingPathComponent(name)
    let data = ICNSConverter.container(png1x: pngData(w1, h1), png2x: pngData(w2, h2))
    try! data.write(to: url)
    return url
}

func writePNG(_ name: String, _ w: Int, _ h: Int) -> URL {
    let url = tmp.appendingPathComponent(name)
    try! pngData(w, h).write(to: url)
    return url
}

print("OC Theme Studio · validator regression tests")

// 1) Unknown name with 256/512 must be rejected. This is the exact leak the
//    old bootIconStems whitelist had: Windows11 was listed, MyDistro was not.
let unknownBig = writeICNS("MyDistro.icns", w1: 256, h1: 256, w2: 512, h2: 512)
let unknownVerdict = ResourceValidator.validate(unknownBig, role: .image)
check("未知名称的 256/512 启动项图标被拦截", !unknownVerdict.ok, unknownVerdict.reason)

// 2) The apply path's downsample produces a validator-OK icon.
let bigPNG = writePNG("source256.png", 256, 256)
let downsampled = tmp.appendingPathComponent("MyDistro_down.icns")
_ = try? ICNSConverter.convert(source: bigPNG, to: downsampled, spec: .icon, fit: .contain)
let downVerdict = ResourceValidator.validate(downsampled, role: .image)
check("降采样后的图标通过校验", downVerdict.ok, downVerdict.reason)
let downLayers = ICNSConverter.inspect(downsampled)
check("降采样产物为 ic07=128 / ic13=256",
      downLayers.contains { $0.0 == "ic07" && $0.1 == 128 && $0.2 == 128 }
        && downLayers.contains { $0.0 == "ic13" && $0.1 == 256 && $0.2 == 256 },
      "\(downLayers)")

// 3) Correctly sized unknown icon stays valid (no false positive).
let normal = writeICNS("MyDistro_ok.icns", w1: 128, h1: 128, w2: 256, h2: 256)
let normalVerdict = ResourceValidator.validate(normal, role: .image)
check("未知名称的 128/256 启动项图标通过", normalVerdict.ok, normalVerdict.reason)

// 4) Exceptions proven by the user's screenshot: 16:9 wallpaper and the
//    128x64 ToggleSIP switch are artwork, not boot-entry icons.
let background = writeICNS("Background.icns", w1: 1920, h1: 1080, w2: 3840, h2: 2160)
check("1920x1080 背景图不被误伤",
      ResourceValidator.validate(background, role: .image).ok)
let toggle = writeICNS("ToggleSIP.icns", w1: 128, h1: 64, w2: 256, h2: 128)
check("128x64 ToggleSIP 开关图不被误伤",
      ResourceValidator.validate(toggle, role: .image).ok)

// 5) Fixed UI controls keep their OpenCanopy geometry, including allowLess.
let cursor = writeICNS("Cursor.icns", w1: 24, h1: 24, w2: 56, h2: 80)
check("Cursor 小尺寸仍按 allowLess 规则通过",
      ResourceValidator.validate(cursor, role: .image).ok)
let selected = writeICNS("Selected.icns", w1: 144, h1: 144, w2: 288, h2: 288)
check("Selected 144x144 精确尺寸通过",
      ResourceValidator.validate(selected, role: .image).ok)
let pathLikeSelected = writeICNS("Legion-EFI\\EFI\\OC\\Selected.icns",
                                 w1: 144, h1: 144, w2: 288, h2: 288)
check("EFI 导入的带反斜杠路径名仍按 Selected 规则通过",
      ResourceValidator.validate(pathLikeSelected, role: .image).ok)
let badWindows = writeICNS("Windows.icns", w1: 256, h1: 256, w2: 512, h2: 512)
check("Windows 超标仍被拦截（固定规则优先）",
      !ResourceValidator.validate(badWindows, role: .image).ok)

// 6) Byte order: ICNS container length is big-endian; PNG IHDR is big-endian.
//    Reading either as little-endian used to reject every valid icon.
var endianBroken = Data(try! Data(contentsOf: normal))
let le = UInt32(endianBroken.count).littleEndian
withUnsafeBytes(of: le) { raw in
    for i in 0..<4 {
        endianBroken[endianBroken.index(endianBroken.startIndex, offsetBy: 4 + i)] = raw[i]
    }
}
let brokenURL = tmp.appendingPathComponent("EndianBroken.icns")
try! endianBroken.write(to: brokenURL)
let endianVerdict = ResourceValidator.validate(brokenURL, role: .image)
check("小端声明长度被识别为损坏", !endianVerdict.ok, endianVerdict.reason)

let badPayload = tmp.appendingPathComponent("BadPayload.icns")
try! ICNSConverter.container(png1x: Data([1, 2, 3]), png2x: pngData(256, 256))
    .write(to: badPayload)
check("ICNS 内嵌非 PNG 被拦截",
      !ResourceValidator.validate(badPayload, role: .image).ok)

// 7) Asset-library replacement path: JPG staged under an .icns name must be a
//    real 128/256 ICNS, not a renamed PNG (the 2.8.0 bug).
let jpgURL = tmp.appendingPathComponent("source.jpg")
let jpeg = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512,
                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                            isPlanar: false, colorSpaceName: .deviceRGB,
                            bytesPerRow: 0, bitsPerPixel: 0)!
    .representation(using: .jpeg, properties: [:])!
try! jpeg.write(to: jpgURL)
let replaced = tmp.appendingPathComponent("Tool.icns")
try! ICNSConverter.convert(source: jpgURL, to: replaced, spec: .icon, fit: .contain)
let prefix = try! Data(contentsOf: replaced).prefix(4)
check("JPG 替换 .icns 后写入真实 icns 容器",
      String(data: prefix, encoding: .ascii) == "icns")
check("JPG 替换后的图标通过校验",
      ResourceValidator.validate(replaced, role: .image).ok)

// 8) Role scoping: an oversized icon is irrelevant in a non-Image bucket.
check("非 Image 角色不套用启动项尺寸规则",
      ResourceValidator.validate(unknownBig, role: .font).ok)

print("\n结果：\(passed) 通过，\(failed.count) 失败")
if !failed.isEmpty {
    for f in failed { print("  - \(f)") }
    exit(1)
}
