import Foundation
import CoreGraphics
import ImageIO

enum IconFailure: Error {case bitmap,write}
for scale in [2,3]{
    let size=60*scale
    guard let c=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:4*size,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue) else{throw IconFailure.bitmap}
    c.scaleBy(x:CGFloat(size)/100,y:CGFloat(size)/100)
    c.setFillColor(CGColor(red:0.08,green:0.11,blue:0.15,alpha:1));c.fill(CGRect(x:0,y:0,width:100,height:100))
    c.setStrokeColor(CGColor(red:0.45,green:0.9,blue:0.8,alpha:1));c.setLineWidth(8)
    c.strokeEllipse(in:CGRect(x:23,y:23,width:54,height:54))
    c.move(to:CGPoint(x:26,y:15));c.addLine(to:CGPoint(x:74,y:85));c.strokePath()
    let path=URL(fileURLWithPath:CommandLine.arguments[1]+"/Icon60@\(scale)x.png")
    guard let image=c.makeImage(),let file=CGImageDestinationCreateWithURL(path as CFURL,"public.png" as CFString,1,nil) else{throw IconFailure.write}
    CGImageDestinationAddImage(file,image,nil)
    if !CGImageDestinationFinalize(file){throw IconFailure.write}
}
