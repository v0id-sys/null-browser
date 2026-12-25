import AppKit
for scale in [2,3]{
    let size=60*scale
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:3,hasAlpha:false,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let graphics=NSGraphicsContext(bitmapImageRep:bitmap)!;let c=graphics.cgContext
    c.scaleBy(x:CGFloat(size)/100,y:CGFloat(size)/100)
    c.setFillColor(CGColor(red:0.08,green:0.11,blue:0.15,alpha:1));c.fill(CGRect(x:0,y:0,width:100,height:100))
    c.setStrokeColor(CGColor(red:0.45,green:0.9,blue:0.8,alpha:1));c.setLineWidth(8)
    c.strokeEllipse(in:CGRect(x:23,y:23,width:54,height:54))
    c.move(to:CGPoint(x:26,y:15));c.addLine(to:CGPoint(x:74,y:85));c.strokePath()
    graphics.flushGraphics()
    try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]+"/Icon60@\(scale)x.png"))
}
