import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

// Draw at 1024 px and let iconutil make the complete macOS icon family.
let image = NSImage(size:NSSize(width:1024,height:1024))
image.lockFocus()
NSColor.clear.setFill(); NSBezierPath(rect:NSRect(x:0,y:0,width:1024,height:1024)).fill()
func tile(_ rect: NSRect, _ radius: CGFloat, _ color: NSColor) {
    color.setFill(); NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
}
let plate = NSBezierPath(roundedRect:NSRect(x:76,y:76,width:872,height:872),xRadius:197,yRadius:197)
NSGradient(starting:NSColor(srgbRed:0.075,green:0.24,blue:0.28,alpha:1),
           ending:NSColor(srgbRed:0.025,green:0.09,blue:0.16,alpha:1))!.draw(in:plate,angle:60)
let shadow = NSShadow(); shadow.shadowBlurRadius = 32; shadow.shadowOffset = NSSize(width:0,height:-13)
shadow.shadowColor = NSColor.black.withAlphaComponent(0.33); NSGraphicsContext.saveGraphicsState(); shadow.set()
tile(NSRect(x:227,y:286,width:480,height:402),63,NSColor(srgbRed:0.17,green:0.63,blue:0.62,alpha:1))
NSGraphicsContext.restoreGraphicsState()
let sheet = NSBezierPath(roundedRect:NSRect(x:319,y:361,width:480,height:402),xRadius:63,yRadius:63)
NSGradient(starting:NSColor(srgbRed:0.48,green:0.92,blue:0.80,alpha:1),ending:NSColor(srgbRed:0.88,green:1,blue:0.92,alpha:1))!.draw(in:sheet,angle:65)
let ink = NSColor(srgbRed:0.065,green:0.25,blue:0.28,alpha:1)
tile(NSRect(x:389,y:449,width:210,height:42),21,ink)
for y in 0..<3 { for x in 0..<3 {
    let alpha = CGFloat(9-(x+2*y))/9
    tile(NSRect(x:405+54*x,y:527+54*y,width:43,height:43),9,ink.withAlphaComponent(alpha))
} }
image.unlockFocus()
let rep = NSBitmapImageRep(data:image.tiffRepresentation!)!
try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
