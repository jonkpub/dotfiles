// One bounded, local conversion per process. No path, URL, file picker or network.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <PDFKit/PDFKit.h>
#import <Vision/Vision.h>
#include <unistd.h>

static NSString *pdfText(NSData *input) {
    PDFDocument *doc = [[PDFDocument alloc] initWithData:input];
    if (!doc || doc.isLocked || !doc.allowsCopying) return nil;
    NSMutableString *text = [NSMutableString string];
    for (NSUInteger i = 0; i < MIN(doc.pageCount, 6); i++) {
        NSString *page = [doc pageAtIndex:i].string;
        if (page.length + text.length > 65535) break;
        if (page.length) [text appendFormat:@"%@\n", page];
    }
    return text;
}

static NSString *imageText(NSData *input) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)input, NULL);
    if (!src) return nil;
    NSDictionary *metadata = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
    NSUInteger w = [metadata[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
    NSUInteger h = [metadata[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
    CFRelease(src);
    if (!w || !h || w > 8192 || h > 8192 || w * h > 16000000) return nil;
    VNRecognizeTextRequest *request = [VNRecognizeTextRequest new];
    request.recognitionLevel = VNRequestTextRecognitionLevelFast; request.usesLanguageCorrection = NO; request.recognitionLanguages = @[@"en-US"];
    VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithData:input options:@{}];
    if (![handler performRequests:@[request] error:NULL]) return nil;
    NSMutableString *text = [NSMutableString string];
    for (VNRecognizedTextObservation *item in request.results) {
        NSString *line = [item topCandidates:1].firstObject.string;
        if (line.length + text.length > 65535) break;
        if (line.length) [text appendFormat:@"%@\n", line];
    }
    return text;
}

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    alarm(10);
    @autoreleasepool {
        @try {
            NSMutableData *input = [NSMutableData data];
            while (input.length < 4194305) {
                NSData *chunk = [[NSFileHandle fileHandleWithStandardInput] readDataOfLength:4194305 - input.length];
                if (!chunk.length) break;
                [input appendData:chunk];
            }
            if (input.length < 8 || input.length > 4194304) return 1;
            NSString *result = nil;
            if (!strcmp(argv[1], "pdf")) result = pdfText(input);
            if (!strcmp(argv[1], "image")) result = imageText(input);
            NSData *bytes = [result dataUsingEncoding:NSUTF8StringEncoding];
            if (!bytes || bytes.length > 65536) return 1;
            [[NSFileHandle fileHandleWithStandardOutput] writeData:bytes];
        } @catch (NSException *exception) {
            return 1;
        }
    }
    return 0;
}
