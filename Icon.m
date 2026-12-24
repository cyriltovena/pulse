#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static NSBitmapImageRep *render(id<MTLComputePipelineState> pipeline, int width, int height) {
    id<MTLDevice> device = pipeline.device;
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
        width:width height:height mipmapped:NO];
    descriptor.storageMode = MTLStorageModeShared;
    descriptor.usage = MTLTextureUsageShaderWrite;
    id<MTLTexture> output = [device newTextureWithDescriptor:descriptor];
    id<MTLCommandBuffer> commands = [device.newCommandQueue commandBuffer];
    id<MTLComputeCommandEncoder> encoder = [commands computeCommandEncoder];
    [encoder setComputePipelineState:pipeline];
    [encoder setTexture:output atIndex:0];
    [encoder dispatchThreads:MTLSizeMake(width, height, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
    [encoder endEncoding];
    [commands commit];
    [commands waitUntilCompleted];
    if (!output || commands.status != MTLCommandBufferStatusCompleted) {
        NSLog(@"Cannot render the material: %@", commands.error);
        return nil;
    }
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    [output getBytes:bitmap.bitmapData bytesPerRow:bitmap.bytesPerRow
              fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
    return bitmap;
}

static BOOL save(NSBitmapImageRep *bitmap, NSString *path) {
    return [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

int main(void) {
    @autoreleasepool {
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        NSError *error = nil;
        NSString *source = [NSString stringWithContentsOfFile:@"Heart.metal" encoding:NSUTF8StringEncoding error:&error];
        NSString *liquid = [NSString stringWithContentsOfFile:@"Liquid.metal" encoding:NSUTF8StringEncoding error:&error];
        if (!source || !liquid) { NSLog(@"Cannot read the Metal source: %@", error); return 1; }
        id<MTLLibrary> library = [device newLibraryWithSource:[source stringByAppendingString:liquid] options:nil error:&error];
        id<MTLFunction> shader = [library newFunctionWithName:@"renderHeart"];
        id<MTLComputePipelineState> pipeline = shader ? [device newComputePipelineStateWithFunction:shader error:&error] : nil;
        if (!pipeline) { NSLog(@"Cannot build the Metal shader: %@", error); return 1; }
        NSBitmapImageRep *heart = render(pipeline, 1024, 1024);
        if (!heart || !save(render(pipeline, 96 * 20, 96), @"build/Pulse-heart.png")) return 1;
        shader = [library newFunctionWithName:@"renderLiquid"];
        pipeline = shader ? [device newComputePipelineStateWithFunction:shader error:&error] : nil;
        if (!pipeline || !save(render(pipeline, 768, 256), @"build/Pulse-liquid.png")) {
            NSLog(@"Cannot build the chart material: %@", error);
            return 1;
        }
        for (int points = 16; points <= 512; points *= 2) {
            if (points == 64) continue;
            for (int scale = 1; scale <= 2; scale++) {
                int side = points * scale;
                NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
                    pixelsWide:side pixelsHigh:side bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
                    isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithBitmapImageRep:image];
                CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
                CGContextScaleCTM(ctx, side / 1024., side / 1024.);
                NSBezierPath *tile = [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(100, 100, 824, 824)
                                                                     xRadius:186 yRadius:186];
                NSColor *top = [NSColor colorWithSRGBRed:.23 green:.12 blue:.16 alpha:1];
                NSColor *base = [NSColor colorWithSRGBRed:.04 green:.04 blue:.08 alpha:1];
                [[[NSGradient alloc] initWithStartingColor:base endingColor:top] drawInBezierPath:tile angle:80];
                tile.lineWidth = 8;
                [[NSColor colorWithSRGBRed:.32 green:.22 blue:.26 alpha:1] setStroke];
                [tile stroke];
                NSShadow *shadow = [NSShadow new];
                shadow.shadowBlurRadius = side * .06;
                shadow.shadowColor = [NSColor colorWithSRGBRed:1 green:.08 blue:.18 alpha:.55];
                [shadow set];
                CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
                CGContextDrawImage(ctx, CGRectMake(177, 154, 670, 670), heart.CGImage);
                [NSGraphicsContext restoreGraphicsState];
                NSString *path = [NSString stringWithFormat:@"build/Pulse.iconset/icon_%dx%d%@.png",
                                                            points, points, scale == 2 ? @"@2x" : @""];
                if (!save(image, path)) return 1;
            }
        }
    }
    return 0;
}
