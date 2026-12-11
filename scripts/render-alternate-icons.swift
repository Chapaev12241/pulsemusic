import AppKit
import Foundation
import ImageIO

// Keep the existing Pulse silhouette; seasonal variants change its material and accent only.
for (name, tint) in [("PulseAurora", NSColor(srgbRed: 0.35, green: 0.94, blue: 0.78, alpha: 1)),
                      ("PulseWinter", NSColor(srgbRed: 0.74, green: 0.86, blue: 1, alpha: 1))] {
    let folder = "ios/Pulse/Assets.xcassets/\(name).appiconset"
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.translateBy(x: 0, y: 1024); c.scaleBy(x: 2, y: -2)
    let ink = NSColor(srgbRed: 16/255, green: 19/255, blue: 20/255, alpha: 1).cgColor
    c.setFillColor(ink); c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [tint.withAlphaComponent(0.05).cgColor, tint.withAlphaComponent(0.25).cgColor] as CFArray, locations: [0,1])!
    c.drawLinearGradient(gradient, start: CGPoint(x: 80,y: 40), end: CGPoint(x: 490,y: 512), options: [])
    c.setFillColor(tint.cgColor); c.fillEllipse(in: CGRect(x: 84,y: 84,width: 344,height: 344))
    c.setFillColor(ink)
    c.addPath(CGPath(roundedRect: CGRect(x: 188,y: 166,width: 52,height: 196), cornerWidth: 26, cornerHeight: 26, transform: nil)); c.fillPath()
    c.addPath(CGPath(roundedRect: CGRect(x: 188,y: 166,width: 148,height: 144), cornerWidth: 26, cornerHeight: 26, transform: nil)); c.fillPath()
    c.setFillColor(tint.cgColor); c.fillEllipse(in: CGRect(x: 232,y: 206,width: 60,height: 60))
    if name == "PulseWinter" {
        c.setFillColor(NSColor.white.cgColor)
        for (x,y,r) in [(401.0,99.0,24.0),(111.0,390.0,12.0),(430.0,351.0,8.0)] {
            let p = CGMutablePath(); p.move(to: CGPoint(x:x,y:y-r)); p.addLine(to: CGPoint(x:x+r*0.25,y:y-r*0.25));p.addLine(to: CGPoint(x:x+r,y:y));p.addLine(to: CGPoint(x:x+r*0.25,y:y+r*0.25));p.addLine(to: CGPoint(x:x,y:y+r));p.addLine(to: CGPoint(x:x-r*0.25,y:y+r*0.25));p.addLine(to: CGPoint(x:x-r,y:y));p.addLine(to: CGPoint(x:x-r*0.25,y:y-r*0.25));p.closeSubpath(); c.addPath(p);c.fillPath()
        }
    }
    let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: folder + "/Icon.png") as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, c.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Icon export failed") }
    let json: [String:Any] = ["images": [["filename":"Icon.png","idiom":"universal","platform":"ios","size":"1024x1024"]],"info":["author":"xcode","version":1]]
    try JSONSerialization.data(withJSONObject: json, options: .prettyPrinted).write(to: URL(fileURLWithPath: folder + "/Contents.json"))
}
