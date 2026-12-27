import CoreGraphics
import Foundation
import ImageIO

let urlOut = URL(fileURLWithPath:CommandLine.arguments[1])
let out = CGImageDestinationCreateWithURL(urlOut as CFURL,"com.apple.icns" as CFString,10,nil)!
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let c = CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,bytesPerRow:0,
                          space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        let factor = CGFloat(pixels)/1024
        c.scaleBy(x:factor,y:factor)
        func box(_ rect:CGRect,_ radius:CGFloat,_ rgb:Int) {
            c.addPath(CGPath(roundedRect:rect,cornerWidth:radius,cornerHeight:radius,transform:nil))
            c.setFillColor(red:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,
                           blue:CGFloat(rgb&255)/255,alpha:1)
            c.fillPath()
        }
        box(CGRect(x:92,y:92,width:840,height:840),192,0x10233F)
        box(CGRect(x:216,y:220,width:273,height:584),56,0x58DEC4)
        box(CGRect(x:535,y:535,width:273,height:269),56,0xF5F9FF)
        box(CGRect(x:535,y:220,width:273,height:269),56,0x80ACF8)
        CGImageDestinationAddImage(out,c.makeImage()!,[kCGImagePropertyDPIWidth:72*scale,kCGImagePropertyDPIHeight:72*scale] as CFDictionary)
    }
}

precondition(CGImageDestinationFinalize(out))

// Decode every representation, including both Retina and standard variants.
let source = CGImageSourceCreateWithURL(urlOut as CFURL, nil)!
let widths = (0..<CGImageSourceGetCount(source)).map { index -> Int in
    let image = CGImageSourceCreateImageAtIndex(source, index, nil)!
    precondition(image.height == image.width)
    return image.width
}
precondition(widths.sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024])
