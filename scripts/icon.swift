import AppKit

// Original vector artwork, rendered at each iconset scale.
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:pixels,pixelsHigh:pixels,bitsPerSample:8,
                                      samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                                      bytesPerRow:0,bitsPerPixel:0)!
        let context = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = context
        let g = context.cgContext
        g.scaleBy(x:CGFloat(pixels)/1024,y:CGFloat(pixels)/1024)
        g.setShadow(offset:CGSize(width:0,height:-12),blur:24,color:NSColor.black.withAlphaComponent(0.25).cgColor)
        let base = NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:187,yRadius:187)
        NSColor(calibratedRed:0.015,green:0.34,blue:0.66,alpha:1).setFill()
        base.fill()
        g.setShadow(offset:.zero,blur:0,color:nil)
        g.setLineCap(.round)
        g.setLineJoin(.round)
        g.setLineWidth(54)
        g.setStrokeColor(NSColor.white.cgColor)
        g.move(to:CGPoint(x:506,y:352))
        g.addLine(to:CGPoint(x:294,y:352))
        g.addQuadCurve(to:CGPoint(x:246,y:400),control:CGPoint(x:246,y:352))
        g.addLine(to:CGPoint(x:246,y:675))
        g.addQuadCurve(to:CGPoint(x:294,y:723),control:CGPoint(x:246,y:723))
        g.addLine(to:CGPoint(x:662,y:723))
        g.addQuadCurve(to:CGPoint(x:710,y:675),control:CGPoint(x:710,y:723))
        g.addLine(to:CGPoint(x:710,y:644))
        g.strokePath()
        g.move(to:CGPoint(x:374,y:268))
        g.addLine(to:CGPoint(x:506,y:268))
        g.strokePath()
        g.setStrokeColor(NSColor(calibratedRed:0.39,green:0.96,blue:0.98,alpha:1).cgColor)
        g.addPath(CGPath(roundedRect:CGRect(x:592,y:264,width:196,height:295),cornerWidth:39,cornerHeight:39,transform:nil))
        g.strokePath()
        g.move(to:CGPoint(x:362,y:535))
        g.addLine(to:CGPoint(x:510,y:535))
        g.move(to:CGPoint(x:457,y:588))
        g.addLine(to:CGPoint(x:510,y:535))
        g.addLine(to:CGPoint(x:457,y:482))
        g.strokePath()
        NSGraphicsContext.current = nil
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(filePath:"build/GokturkConnect.iconset/\(name)"))
    }
}
