// The editor for notes: a text view of macOS, so undo, spelling, input methods and VoiceOver work as everywhere.
// The text looks formatted while you write. Outside of here, a note is Markdown.
// Each paragraph has a kind. Bullets, numbers, checkboxes and the bar of a quote are drawn beside the text and are no part of it.
#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#include <fcntl.h>
#include <stdint.h>
#include <unistd.h>

extern void *blood_mac_nswindow(uint64_t host);

typedef NS_ENUM(NSInteger, Kind) { Plain, Big, Middle, Small, Quote, Bullet, Number, Todo, Done };
static NSString *const KindKey = @"NavKind", *const LevelKey = @"NavLevel", *const BoldKey = @"NavBold", *const ItalicKey = @"NavItalic";
static NSString *const OwnType = @"io.github.starmap-navigator.note";
static const NSInteger Deepest = 4;
static const CGFloat Step = 24;
// Air between a list or a quote and what is above it.
static const CGFloat Apart = 6;

static BOOL IsList(NSInteger k) { return k >= Bullet; }
static NSInteger Clamp(NSInteger n, NSInteger most) { return MAX(0, MIN(n, most)); }

#pragma mark Paragraphs

// Adds one paragraph. The line break before it belongs to the paragraph above.
static void Put(NSMutableAttributedString *out, NSInteger *count, NSInteger kind, NSInteger level, NSAttributedString *line) {
    if (*count > 0) {
        NSDictionary *above = out.length ? [out attributesAtIndex:out.length - 1 effectiveRange:NULL] : nil;
        BOOL fresh = out.length && [out.string characterAtIndex:out.length - 1] == '\n';
        // An empty paragraph has nothing but its line break.
        NSDictionary *a = above && !fresh ? @{ KindKey: above[KindKey], LevelKey: above[LevelKey] } : @{ KindKey: @(Plain), LevelKey: @0 };
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:a]];
    }
    NSUInteger from = out.length;
    [out appendAttributedString:line];
    [out addAttributes:@{ KindKey: @(kind), LevelKey: @(IsList(kind) ? Clamp(level, Deepest) : 0) } range:NSMakeRange(from, line.length)];
    *count += 1;
}

static NSURL *SafeLink(NSString *text) {
    NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!t.length) return nil;
    NSURL *u = [NSURL URLWithString:t];
    if (!u.scheme.length || ([t rangeOfString:@"://"].location == NSNotFound && ![u.scheme isEqualToString:@"mailto"])) {
        if ([t rangeOfString:@"."].location == NSNotFound || [t rangeOfString:@" "].location != NSNotFound) return nil;
        u = [NSURL URLWithString:[@"https://" stringByAppendingString:t]];
    }
    // Nothing that starts a program or opens a file.
    return [@[ @"http", @"https", @"mailto" ] containsObject:u.scheme.lowercaseString ?: @""] ? u : nil;
}

static NSDictionary *Inline(BOOL bold, BOOL italic, NSURL *link) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (bold) d[BoldKey] = @YES;
    if (italic) d[ItalicKey] = @YES;
    if (link) d[NSLinkAttributeName] = link;
    return d;
}

#pragma mark Markdown

static BOOL IsMark(unichar c) { return c < 128 && ispunct(c); }

static NSAttributedString *ReadInline(NSString *s) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSMutableString *run = [NSMutableString string];
    __block BOOL bold = NO, italic = NO;
    __block NSURL *link = nil;
    void (^flush)(void) = ^{
        if (run.length) [out appendAttributedString:[[NSAttributedString alloc] initWithString:[run copy] attributes:Inline(bold, italic, link)]];
        [run setString:@""];
    };
    NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' && i + 1 < n && IsMark([s characterAtIndex:i + 1])) { i++; [run appendFormat:@"%C", [s characterAtIndex:i]]; continue; }
        if (c == '*') {
            flush();
            if (i + 1 < n && [s characterAtIndex:i + 1] == '*') { bold = !bold; i++; } else italic = !italic;
            continue;
        }
        if (c == '[' && !link) {
            // Only a whole link counts.
            NSRange mid = NSMakeRange(NSNotFound, 0);
            for (NSUInteger k = i + 1; k + 1 < n; k++) {
                unichar d = [s characterAtIndex:k];
                if (d == '\\') { k++; continue; }
                if (d == ']') { if ([s characterAtIndex:k + 1] == '(') mid = NSMakeRange(k, 2); break; }
            }
            NSRange end = mid.location == NSNotFound ? mid : [s rangeOfString:@")" options:0 range:NSMakeRange(NSMaxRange(mid), n - NSMaxRange(mid))];
            NSURL *u = end.location == NSNotFound ? nil : SafeLink([s substringWithRange:NSMakeRange(NSMaxRange(mid), end.location - NSMaxRange(mid))]);
            if (u) { flush(); link = u; continue; }
        }
        if (c == ']' && link) {
            flush();
            link = nil;
            i = [s rangeOfString:@")" options:0 range:NSMakeRange(i, n - i)].location;
            continue;
        }
        [run appendFormat:@"%C", c];
    }
    flush();
    return out;
}

// What a line begins with. `*skip` is where its text starts.
static NSInteger KindOfLine(NSString *line, NSInteger *level, NSUInteger *skip) {
    NSUInteger i = 0, n = line.length;
    while (i < n && [line characterAtIndex:i] == ' ') i++;
    *level = Clamp((NSInteger)(i + 1) / 4, Deepest);
    NSString *s = [line substringFromIndex:i];
    NSArray *begins = @[ @[ @"# ", @(Big) ], @[ @"## ", @(Middle) ], @[ @"### ", @(Small) ], @[ @"> ", @(Quote) ], @[ @"- [ ] ", @(Todo) ], @[ @"- [x] ", @(Done) ], @[ @"- ", @(Bullet) ] ];
    for (NSArray *b in begins) if ([s hasPrefix:b[0]]) { *skip = i + [b[0] length]; return [b[1] integerValue]; }
    NSUInteger d = 0;
    while (d < s.length && d < 9 && isdigit([s characterAtIndex:d])) d++;
    if (d && d + 1 < s.length && [s characterAtIndex:d] == '.' && [s characterAtIndex:d + 1] == ' ') { *skip = i + d + 2; return Number; }
    *skip = 0;
    *level = 0;
    return Plain;
}

static NSMutableAttributedString *FromMarkdown(NSString *text) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSInteger count = 0;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) continue;
        if ([line isEqualToString:@"<br>"]) { Put(out, &count, Plain, 0, [NSAttributedString new]); continue; }
        NSInteger level = 0;
        NSUInteger skip = 0;
        NSInteger kind = KindOfLine(line, &level, &skip);
        Put(out, &count, kind, level, ReadInline([line substringFromIndex:skip]));
    }
    return out;
}

static NSString *WriteInline(NSAttributedString *all, NSRange r, BOOL plain) {
    NSMutableString *out = [NSMutableString string];
    __block BOOL bold = NO, italic = NO;
    __block NSURL *link = nil;
    void (^turn)(BOOL, BOOL, NSURL *) = ^(BOOL b, BOOL i, NSURL *l) {
        BOOL other = l != link && ![l isEqual:link];
        // The marks close inside of a link that ends.
        if (other && link) {
            if (italic) [out appendString:@"*"];
            if (bold) [out appendString:@"**"];
            bold = italic = NO;
            NSString *u = [[link.absoluteString stringByReplacingOccurrencesOfString:@"(" withString:@"%28"] stringByReplacingOccurrencesOfString:@")" withString:@"%29"];
            [out appendFormat:@"](%@)", u];
        }
        if (other && l) {
            if (italic) [out appendString:@"*"];
            if (bold) [out appendString:@"**"];
            bold = italic = NO;
            [out appendString:@"["];
        }
        link = l;
        if (italic && !i) [out appendString:@"*"];
        if (bold != b) [out appendString:@"**"];
        if (!italic && i) [out appendString:@"*"];
        bold = b;
        italic = i;
    };
    [all enumerateAttributesInRange:r options:0 usingBlock:^(NSDictionary *a, NSRange part, BOOL *stop) {
        id l = a[NSLinkAttributeName];
        turn(a[BoldKey] != nil, a[ItalicKey] != nil, SafeLink([l isKindOfClass:NSURL.class] ? [l absoluteString] : l ?: @""));
        NSString *s = [all.string substringWithRange:part];
        for (NSUInteger i = 0; i < s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c == '\n' || c == '\r') continue;
            if (c < 128 && strchr("\\*_[]`<", c)) [out appendString:@"\\"];
            [out appendFormat:@"%C", c];
        }
    }];
    turn(NO, NO, nil);
    if (!plain) return out;
    // A paragraph that only looks like a list or a heading.
    NSInteger level;
    NSUInteger skip;
    NSString *probe = [out stringByAppendingString:@" "];
    NSUInteger at = 0;
    while (at < out.length && [out characterAtIndex:at] == ' ') at++;
    if (at < out.length && strchr("#>-+", [out characterAtIndex:at] < 128 ? [out characterAtIndex:at] : 'a')) [out insertString:@"\\" atIndex:at];
    else if (KindOfLine(probe, &level, &skip) == Number) [out insertString:@"\\" atIndex:[out rangeOfString:@"."].location];
    return out;
}

static NSInteger Value(NSAttributedString *t, NSString *key, NSUInteger at) { return at < t.length ? [[t attribute:key atIndex:at effectiveRange:NULL] integerValue] : 0; }

// Calls `each` for every paragraph with its range, without the line break.
static void Paragraphs(NSString *s, void (^each)(NSRange text, NSRange whole)) {
    NSUInteger at = 0;
    while (at < s.length) {
        NSUInteger end, body;
        [s getParagraphStart:NULL end:&end contentsEnd:&body forRange:NSMakeRange(at, 0)];
        each(NSMakeRange(at, body - at), NSMakeRange(at, end - at));
        at = end;
    }
}

static NSString *ToMarkdown(NSAttributedString *t) {
    NSMutableString *out = [NSMutableString string];
    NSArray *marks = @[ @"", @"# ", @"## ", @"### ", @"> ", @"- ", @"1. ", @"- [ ] ", @"- [x] " ];
    __block NSInteger above = -1;
    __block NSMutableArray<NSNumber *> *counts = nil;
    Paragraphs(t.string, ^(NSRange r, NSRange whole) {
        NSInteger kind = Clamp(Value(t, KindKey, whole.location), Done), level = IsList(kind) ? Clamp(Value(t, LevelKey, whole.location), Deepest) : 0;
        BOOL together = (IsList(kind) && IsList(above)) || (kind == Quote && above == Quote);
        if (above >= 0) [out appendString:together ? @"\n" : @"\n\n"];
        if (!counts || !IsList(kind)) counts = [@[ @0, @0, @0, @0, @0 ] mutableCopy];
        for (NSInteger l = level + 1; l <= Deepest; l++) counts[l] = @0;
        counts[level] = kind == Number ? @(counts[level].integerValue + 1) : @0;
        NSString *text = WriteInline(t, r, kind == Plain);
        [out appendString:[@"" stringByPaddingToLength:level * 4 withString:@" " startingAtIndex:0]];
        [out appendString:kind == Number ? [NSString stringWithFormat:@"%@. ", counts[level]] : marks[kind]];
        [out appendString:kind == Plain && ![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length ? @"<br>" : text];
        above = kind;
    });
    return out;
}

#pragma mark What other apps have on the clipboard

static NSString *Entity(NSString *name) {
    static NSDictionary *known;
    if (!known) known = @{ @"amp": @"&", @"lt": @"<", @"gt": @">", @"quot": @"\"", @"apos": @"'", @"nbsp": @" ", @"mdash": @"\u2014", @"ndash": @"\u2013", @"hellip": @"\u2026", @"rsquo": @"\u2019", @"lsquo": @"\u2018", @"rdquo": @"\u201d", @"ldquo": @"\u201c", @"deg": @"\u00b0", @"times": @"\u00d7", @"middot": @"\u00b7", @"bull": @"\u2022" };
    if (known[name]) return known[name];
    if (![name hasPrefix:@"#"]) return nil;
    unsigned code = 0;
    if ([name.lowercaseString hasPrefix:@"#x"]) [[NSScanner scannerWithString:[name substringFromIndex:2]] scanHexInt:&code];
    else code = (unsigned)[name substringFromIndex:1].integerValue;
    if (code == 160) return @" ";
    if (code < 32 || code > 0x10FFFF || (code >= 0xD800 && code < 0xE000)) return @"";
    uint32_t le = NSSwapHostIntToLittle(code);
    return [[NSString alloc] initWithBytes:&le length:4 encoding:NSUTF32LittleEndianStringEncoding];
}

static NSString *Attribute(NSString *tag, NSString *name) {
    NSRegularExpression *x = [NSRegularExpression regularExpressionWithPattern:[NSString stringWithFormat:@"[\\s\"']%@\\s*=\\s*(\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", name] options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *m = [x firstMatchInString:tag options:0 range:NSMakeRange(0, tag.length)];
    for (NSUInteger i = 2; m && i < 5; i++) if ([m rangeAtIndex:i].location != NSNotFound) return [tag substringWithRange:[m rangeAtIndex:i]];
    return nil;
}

// Reads the formatting that a note knows. macOS could read HTML too, but it would load pictures from the internet.
static NSMutableAttributedString *FromHTML(NSString *html) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSMutableAttributedString *line = [NSMutableAttributedString new];
    __block NSInteger count = 0;
    // What is open, each with the state before it.
    NSMutableArray<NSDictionary *> *open = [NSMutableArray array];
    __block NSDictionary *now = @{ @"kind": @(Plain), @"level": @(-1) };
    __block NSInteger box = -1;
    NSSet *blocks = [NSSet setWithArray:[@"p div h1 h2 h3 h4 h5 h6 li ul ol blockquote pre table tr section article header footer main nav aside dl dt dd figure figcaption body html hr" componentsSeparatedByString:@" "]];
    NSSet *single = [NSSet setWithArray:[@"br img hr input meta link wbr source col area base embed" componentsSeparatedByString:@" "]];
    NSSet *silent = [NSSet setWithArray:[@"script style head title template noscript svg" componentsSeparatedByString:@" "]];
    void (^flush)(BOOL) = ^(BOOL always) {
        while (line.length && [line.string hasSuffix:@" "]) [line deleteCharactersInRange:NSMakeRange(line.length - 1, 1)];
        if (line.length || always) Put(out, &count, box >= 0 ? box : [now[@"kind"] integerValue], [now[@"level"] integerValue], line);
        if (line.length) box = -1;
        [line setAttributedString:[NSAttributedString new]];
    };
    NSUInteger i = 0, n = html.length;
    while (i < n) {
        unichar c = [html characterAtIndex:i];
        NSRange rest = NSMakeRange(i, n - i);
        if (c == '<') {
            if ([html rangeOfString:@"<!--" options:NSAnchoredSearch range:rest].length) {
                NSRange e = [html rangeOfString:@"-->" options:0 range:rest];
                i = e.length ? NSMaxRange(e) : n;
                continue;
            }
            NSRange e = [html rangeOfString:@">" options:0 range:rest];
            if (!e.length) break;
            NSString *tag = [html substringWithRange:NSMakeRange(i + 1, e.location - i - 1)];
            i = NSMaxRange(e);
            BOOL closes = [tag hasPrefix:@"/"];
            NSString *body = closes ? [tag substringFromIndex:1] : tag;
            NSRange stop = [body rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r\n/"]];
            NSString *name = (stop.length ? [body substringToIndex:stop.location] : body).lowercaseString;
            if (!name.length || [name hasPrefix:@"!"] || [name hasPrefix:@"?"]) continue;
            if ([silent containsObject:name] && !closes) {
                NSRange last = [html rangeOfString:[@"</" stringByAppendingString:name] options:NSCaseInsensitiveSearch range:NSMakeRange(i, n - i)];
                if (last.length) { NSRange g = [html rangeOfString:@">" options:0 range:NSMakeRange(last.location, n - last.location)]; i = g.length ? NSMaxRange(g) : n; }
                continue;
            }
            if ([name isEqualToString:@"br"]) { flush(line.length > 0); continue; }
            if ([name isEqualToString:@"input"]) { if ([Attribute(tag, @"type").lowercaseString isEqualToString:@"checkbox"]) box = [tag.lowercaseString rangeOfString:@"checked"].length ? Done : Todo; continue; }
            if ([blocks containsObject:name]) flush(NO);
            if ([single containsObject:name]) continue;
            if (closes) {
                for (NSInteger k = (NSInteger)open.count - 1; k >= 0; k--) if ([open[k][@"name"] isEqualToString:name]) {
                    now = open[k][@"before"];
                    [open removeObjectsInRange:NSMakeRange(k, open.count - k)];
                    break;
                }
                continue;
            }
            [open addObject:@{ @"name": name, @"before": now }];
            NSMutableDictionary *next = [now mutableCopy];
            if ([name isEqualToString:@"b"] || [name isEqualToString:@"strong"]) next[@"bold"] = @YES;
            if ([name isEqualToString:@"i"] || [name isEqualToString:@"em"]) next[@"italic"] = @YES;
            NSString *style = [Attribute(tag, @"style").lowercaseString stringByReplacingOccurrencesOfString:@" " withString:@""];
            if (style.length && ![blocks containsObject:name]) {
                if ([style rangeOfString:@"font-weight:(bold|[6-9]00)" options:NSRegularExpressionSearch].length) next[@"bold"] = @YES;
                if ([style rangeOfString:@"font-weight:(normal|[1-5]00)" options:NSRegularExpressionSearch].length) [next removeObjectForKey:@"bold"];
                if ([style rangeOfString:@"font-style:italic"].length) next[@"italic"] = @YES;
                if ([style rangeOfString:@"font-style:normal"].length) [next removeObjectForKey:@"italic"];
            }
            if ([name isEqualToString:@"a"]) { NSURL *u = SafeLink(Attribute(tag, @"href") ?: @""); if (u) next[@"link"] = u; }
            if (name.length == 2 && [name characterAtIndex:0] == 'h' && isdigit([name characterAtIndex:1])) next[@"kind"] = @(MIN([name characterAtIndex:1] - '0', 3));
            if ([name isEqualToString:@"blockquote"]) next[@"kind"] = @(Quote);
            if ([name isEqualToString:@"ul"] || [name isEqualToString:@"ol"]) { next[@"list"] = @([name isEqualToString:@"ul"] ? Bullet : Number); next[@"level"] = @([now[@"level"] integerValue] + 1); }
            if ([name isEqualToString:@"li"]) { next[@"kind"] = next[@"list"] ?: @(Bullet); box = -1; }
            now = next;
            continue;
        }
        NSString *piece = nil;
        if (c == '&') {
            NSRange e = [html rangeOfString:@";" options:0 range:NSMakeRange(i, MIN(n - i, 12))];
            if (e.length) piece = Entity([html substringWithRange:NSMakeRange(i + 1, e.location - i - 1)]);
            if (piece) i = NSMaxRange(e);
        }
        if (!piece) {
            NSRange e = [html rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"<&"] options:0 range:NSMakeRange(i + 1, n - i - 1)];
            NSUInteger to = e.length ? e.location : n;
            piece = [html substringWithRange:NSMakeRange(i, to - i)];
            i = to;
        }
        piece = [piece stringByReplacingOccurrencesOfString:@"[\\s\u00a0]+" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, piece.length)];
        if ([piece hasPrefix:@" "] && (!line.length || [line.string hasSuffix:@" "])) piece = [piece substringFromIndex:1];
        if (piece.length) [line appendAttributedString:[[NSAttributedString alloc] initWithString:piece attributes:Inline(now[@"bold"] != nil && [now[@"kind"] integerValue] != Big && [now[@"kind"] integerValue] != Middle && [now[@"kind"] integerValue] != Small, now[@"italic"] != nil, now[@"link"])]];
    }
    flush(NO);
    return out;
}

// Text from apps like TextEdit and Pages.
static NSMutableAttributedString *FromRich(NSAttributedString *t) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    __block NSInteger count = 0;
    Paragraphs(t.string, ^(NSRange r, NSRange whole) {
        NSParagraphStyle *p = [t attribute:NSParagraphStyleAttributeName atIndex:whole.location effectiveRange:NULL];
        NSTextList *list = p.textLists.lastObject;
        NSInteger kind = p.headerLevel > 0 ? MIN(p.headerLevel, 3) : Plain;
        NSUInteger skip = 0;
        if (list) {
            kind = [list.markerFormat rangeOfString:@"decimal"].length || [list.markerFormat rangeOfString:@"alpha"].length || [list.markerFormat rangeOfString:@"roman"].length ? Number : Bullet;
            if ([list.markerFormat rangeOfString:@"box"].length) kind = Todo;
            if ([list.markerFormat rangeOfString:@"check"].length) kind = Done;
            // The bullet is a part of the text there: a tab, the bullet, and a tab.
            NSRange tab = [t.string rangeOfString:@"^\\t[^\\t]{1,8}\\t" options:NSRegularExpressionSearch range:r];
            if (tab.length) skip = tab.length;
        }
        NSMutableAttributedString *line = [NSMutableAttributedString new];
        if (r.length > skip) [t enumerateAttributesInRange:NSMakeRange(r.location + skip, r.length - skip) options:0 usingBlock:^(NSDictionary *a, NSRange part, BOOL *stop) {
            NSFontDescriptorSymbolicTraits traits = [a[NSFontAttributeName] fontDescriptor].symbolicTraits;
            id l = a[NSLinkAttributeName];
            NSString *s = [[t.string substringWithRange:part] stringByReplacingOccurrencesOfString:@"\ufffc" withString:@""];
            s = [[s stringByReplacingOccurrencesOfString:@"\u2028" withString:@" "] stringByReplacingOccurrencesOfString:@"\t" withString:@" "];
            [line appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:Inline(traits & NSFontDescriptorTraitBold && (kind == Plain || kind > Small), traits & NSFontDescriptorTraitItalic, l ? SafeLink([l isKindOfClass:NSURL.class] ? [l absoluteString] : l) : nil)]];
        }];
        Put(out, &count, kind, (NSInteger)p.textLists.count - 1, line);
    });
    return out;
}

static NSMutableAttributedString *FromPlain(NSString *s) {
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    NSInteger count = 0;
    s = [[s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"] stringByReplacingOccurrencesOfString:@"\r" withString:@"\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\u2028" withString:@"\n"];
    for (NSString *l in [s componentsSeparatedByString:@"\n"]) Put(out, &count, Plain, 0, [[NSAttributedString alloc] initWithString:l]);
    return out;
}

static NSString *Safe(NSString *s) {
    return [[[[s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"] stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"] stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"] stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
}

// For other apps. Without colours, because those of a dark theme can't be read on white.
static NSString *ToHTML(NSAttributedString *t) {
    NSMutableString *out = [NSMutableString stringWithString:@"<meta charset=\"utf-8\">"];
    NSArray *tags = @[ @"p", @"h1", @"h2", @"h3", @"blockquote", @"li", @"li", @"li", @"li" ];
    __block NSString *list = nil;
    Paragraphs(t.string, ^(NSRange r, NSRange whole) {
        NSInteger kind = Clamp(Value(t, KindKey, whole.location), Done);
        NSString *wants = !IsList(kind) ? nil : kind == Number ? @"ol" : @"ul";
        if (list && ![list isEqualToString:wants ?: @""]) [out appendFormat:@"</%@>", list];
        if (wants && ![wants isEqualToString:list ?: @""]) [out appendFormat:@"<%@>", wants];
        list = wants;
        [out appendFormat:@"<%@>%@", tags[kind], kind == Todo ? @"<input type=\"checkbox\"> " : kind == Done ? @"<input type=\"checkbox\" checked> " : @""];
        if (r.length) [t enumerateAttributesInRange:r options:0 usingBlock:^(NSDictionary *a, NSRange part, BOOL *stop) {
            NSString *s = Safe([t.string substringWithRange:part]);
            if (a[ItalicKey]) s = [NSString stringWithFormat:@"<em>%@</em>", s];
            if (a[BoldKey]) s = [NSString stringWithFormat:@"<strong>%@</strong>", s];
            id l = a[NSLinkAttributeName];
            if (l) s = [NSString stringWithFormat:@"<a href=\"%@\">%@</a>", Safe([l isKindOfClass:NSURL.class] ? [l absoluteString] : l), s];
            [out appendString:s];
        }];
        [out appendFormat:@"</%@>", tags[kind]];
    });
    if (list) [out appendFormat:@"</%@>", list];
    return out;
}

#pragma mark The view

@interface NavNote : NSTextView <NSTextViewDelegate>
@property NSUndoManager *undo;
// The last paragraph, while nothing is in it that could keep its kind.
@property NSInteger tailKind, tailLevel;
@property NSFont *plain, *strong, *title;
@property CGFloat size;
@property NSArray<NSColor *> *inks;
@property BOOL changed, loading;
@property int wake;
@property uint32_t told, left;
@property (weak) NSResponder *home;
// What an empty note says.
@property NSString *hintText;
@end

@implementation NavNote

+ (NavNote *)make {
    NSTextStorage *text = [NSTextStorage new];
    NSLayoutManager *layout = [NSLayoutManager new];
    NSTextContainer *room = [[NSTextContainer alloc] initWithSize:NSMakeSize(300, CGFLOAT_MAX)];
    room.widthTracksTextView = YES;
    room.lineFragmentPadding = 0;
    [text addLayoutManager:layout];
    [layout addTextContainer:room];
    NavNote *v = [[NavNote alloc] initWithFrame:NSMakeRect(0, 0, 300, 300) textContainer:room];
    v.undo = [NSUndoManager new];
    v.delegate = v;
    v.wake = -1;
    v.size = 14;
    v.plain = [NSFont systemFontOfSize:14];
    v.strong = v.title = [NSFont boldSystemFontOfSize:14];
    NSColor *c = NSColor.textColor;
    v.inks = @[ c, c, c, c, c ];
    v.richText = YES;
    v.importsGraphics = NO;
    v.allowsUndo = YES;
    v.usesFontPanel = NO;
    v.usesRuler = NO;
    v.usesFindBar = NO;
    v.drawsBackground = NO;
    v.verticallyResizable = YES;
    v.horizontallyResizable = NO;
    v.autoresizingMask = NSViewWidthSizable;
    v.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    v.textContainerInset = NSMakeSize(2, 6);
    v.automaticQuoteSubstitutionEnabled = NO;
    v.automaticDashSubstitutionEnabled = NO;
    v.automaticLinkDetectionEnabled = YES;
    v.continuousSpellCheckingEnabled = YES;
    v.accessibilityLabel = @"Note";
    [v load:@""];
    return v;
}

- (NSUndoManager *)undoManagerForTextView:(NSTextView *)v { return self.undo; }

#pragma mark How it looks

- (NSDictionary *)lookOf:(NSInteger)kind level:(NSInteger)level bold:(BOOL)bold italic:(BOOL)italic link:(id)link {
    NSMutableParagraphStyle *p = [NSMutableParagraphStyle new];
    p.lineSpacing = 2;
    p.paragraphSpacing = kind == Plain ? 6 : kind == Quote || IsList(kind) ? 3 : 4;
    CGFloat in = kind == Quote ? 16 : IsList(kind) ? Step * (level + 1) : 0;
    p.firstLineHeadIndent = p.headIndent = in;
    CGFloat size = kind == Big ? self.size * 1.5 : kind == Middle ? self.size * 1.25 : kind == Small ? self.size * 1.07 : self.size;
    if (kind >= Big && kind <= Small) p.paragraphSpacingBefore = kind == Big ? 8 : 6;
    NSFont *face = kind == Big ? self.title : bold || kind == Middle || kind == Small ? self.strong : self.plain;
    // Some fonts want far more air between their lines than others.
    p.maximumLineHeight = round(size * (kind == Big ? 1.2 : 1.28));
    NSMutableDictionary *a = [@{
        NSFontAttributeName: [NSFont fontWithDescriptor:face.fontDescriptor size:round(size * 2) / 2] ?: face,
        NSForegroundColorAttributeName: link ? self.inks[2] : kind == Quote || kind == Done ? self.inks[1] : self.inks[0],
        NSParagraphStyleAttributeName: p, KindKey: @(kind), LevelKey: @(level)
    } mutableCopy];
    // The fonts of the themes have no italic letters, so they are slanted.
    if (italic) { a[ItalicKey] = @YES; a[NSObliquenessAttributeName] = @0.18; }
    if (bold) a[BoldKey] = @YES;
    // A font with only one weight gets a thin outline of the same colour.
    if (kind != Big && (bold || kind == Middle || kind == Small) && [self.strong.fontName isEqualToString:self.plain.fontName]) a[NSStrokeWidthAttributeName] = @-4;
    if (link) { a[NSLinkAttributeName] = link; a[NSUnderlineStyleAttributeName] = @(NSUnderlineStyleSingle); }
    if (kind == Done) a[NSStrikethroughStyleAttributeName] = @(NSUnderlineStyleSingle);
    return a;
}

- (NSRange)around:(NSRange)r { return [self.string paragraphRangeForRange:NSMakeRange(MIN(r.location, self.string.length), MIN(r.length, self.string.length - MIN(r.location, self.string.length)))]; }

// Gives whole paragraphs the look of their kind. The first letter says the kind, so joined paragraphs become one.
- (void)dress:(NSRange)r {
    NSTextStorage *t = self.textStorage;
    NSRange all = [self around:r];
    // How far the next paragraph is away depends on this one.
    if (NSMaxRange(all) < t.length) all = NSUnionRange(all, [self around:NSMakeRange(NSMaxRange(all), 0)]);
    if (!all.length) return;
    [t beginEditing];
    NSUInteger at = all.location;
    while (at < NSMaxRange(all)) {
        NSRange p = [t.string paragraphRangeForRange:NSMakeRange(at, 0)];
        NSInteger kind = Clamp(Value(t, KindKey, p.location), Done), level = IsList(kind) ? Clamp(Value(t, LevelKey, p.location), Deepest) : 0;
        NSInteger above = p.location ? Clamp(Value(t, KindKey, p.location - 1), Done) : kind;
        BOOL apart = (kind >= Quote || above >= Quote) && !(IsList(kind) && IsList(above)) && kind != above;
        NSMutableArray *runs = [NSMutableArray array];
        [t enumerateAttributesInRange:p options:0 usingBlock:^(NSDictionary *a, NSRange part, BOOL *stop) {
            NSMutableDictionary *look = [[self lookOf:kind level:level bold:a[BoldKey] != nil italic:a[ItalicKey] != nil link:a[NSLinkAttributeName]] mutableCopy];
            if (apart) {
                NSMutableParagraphStyle *s = [look[NSParagraphStyleAttributeName] mutableCopy];
                s.paragraphSpacingBefore += Apart;
                look[NSParagraphStyleAttributeName] = s;
            }
            [runs addObject:@[ [NSValue valueWithRange:part], look ]];
        }];
        for (NSArray *run in runs) [t setAttributes:run[1] range:[run[0] rangeValue]];
        at = NSMaxRange(p);
    }
    [t endEditing];
}

- (void)hint:(NSString *)text { self.hintText = text; self.accessibilityPlaceholderValue = text; }

- (void)load:(NSString *)markdown {
    self.loading = YES;
    NSMutableAttributedString *t = FromMarkdown(markdown);
    [self.undo removeAllActions];
    [self.textStorage setAttributedString:t];
    self.tailKind = Plain;
    self.tailLevel = 0;
    [self dress:NSMakeRange(0, t.length)];
    self.selectedRange = NSMakeRange(t.length, 0);
    [self scrollPoint:NSZeroPoint];
    self.loading = NO;
    self.changed = NO;
    [self settle];
    self.needsDisplay = YES;
}

#pragma mark Where the cursor is

- (BOOL)inTail:(NSUInteger)at { return at >= self.string.length && [self around:NSMakeRange(at, 0)].length == 0; }

- (NSInteger)kindAt:(NSUInteger)at { return [self inTail:at] ? self.tailKind : Value(self.textStorage, KindKey, [self around:NSMakeRange(at, 0)].location); }

- (NSInteger)levelAt:(NSUInteger)at { return [self inTail:at] ? self.tailLevel : Value(self.textStorage, LevelKey, [self around:NSMakeRange(at, 0)].location); }

// What is typed next looks like the paragraph that it goes into.
- (void)settle {
    NSRange r = self.selectedRange;
    NSUInteger n = self.string.length;
    if (r.location > n) return;
    NSRange p = [self around:NSMakeRange(r.location, 0)];
    if (p.length && NSMaxRange(p) == n && ![self.string hasSuffix:@"\n"]) { self.tailKind = Value(self.textStorage, KindKey, p.location); self.tailLevel = Value(self.textStorage, LevelKey, p.location); }
    NSDictionary *before = r.location > p.location ? [self.textStorage attributesAtIndex:r.location - 1 effectiveRange:NULL] : nil;
    self.typingAttributes = [self lookOf:[self kindAt:r.location] level:[self levelAt:r.location] bold:before[BoldKey] != nil italic:before[ItalicKey] != nil link:nil];
    [self tell];
}

- (void)textViewDidChangeSelection:(NSNotification *)n { if (!self.loading) [self settle]; }

- (void)textDidChange:(NSNotification *)n {
    if (self.loading) return;
    self.changed = YES;
    NSRange p = [self around:self.selectedRange];
    if (self.undo.isUndoing || self.undo.isRedoing) [self dress:p];
    else if (p.length) {
        // Two paragraphs became one. It is what the first one was.
        NSTextStorage *t = self.textStorage;
        NSRange r = [self.string paragraphRangeForRange:NSMakeRange(p.location, 0)], same, high;
        id kind = [t attribute:KindKey atIndex:r.location longestEffectiveRange:&same inRange:r], level = [t attribute:LevelKey atIndex:r.location longestEffectiveRange:&high inRange:r];
        if (kind && level && (same.length < r.length || high.length < r.length)) { [self mark:r with:^(NSTextStorage *s) { [s addAttributes:@{ KindKey: kind, LevelKey: level } range:r]; }]; return; }
    }
    self.needsDisplay = YES;
    [self tell];
}

- (BOOL)all:(NSString *)key {
    NSRange r = self.selectedRange;
    if (!r.length) return self.typingAttributes[key] != nil;
    __block BOOL yes = YES, any = NO;
    [self.textStorage enumerateAttribute:key inRange:r options:0 usingBlock:^(id v, NSRange part, BOOL *stop) {
        if (![[self.string substringWithRange:part] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet].length) return;
        any = YES;
        if (!v) yes = NO;
    }];
    return any && yes;
}

// The link at the cursor, with its whole range.
- (id)linkHere:(NSRange *)range {
    NSUInteger n = self.string.length, at = self.selectedRange.location;
    for (NSUInteger k = 0; k < 2; k++) {
        if ((k && !at) || at - k >= n) continue;
        NSRange r;
        id l = [self.textStorage attribute:NSLinkAttributeName atIndex:at - k longestEffectiveRange:&r inRange:NSMakeRange(0, n)];
        if (l) { if (range) *range = r; return l; }
    }
    return nil;
}

- (uint32_t)state {
    uint32_t s = (uint32_t)[self kindAt:self.selectedRange.location];
    if ([self all:BoldKey]) s |= 16;
    if ([self all:ItalicKey]) s |= 32;
    if ([self linkHere:NULL]) s |= 64;
    if (self.window && self.window.firstResponder == self) s |= 128;
    if (self.selectedRange.length) s |= 256;
    return s;
}

// Wakes the window, so the buttons above the note follow.
- (void)tell {
    uint32_t s = [self state];
    if (!self.changed && !self.left && s == self.told) return;
    self.told = s;
    if (self.wake >= 0) (void)write(self.wake, "!", 1);
}

#pragma mark Changes

// Everything goes through here, so it can be undone.
- (BOOL)change:(NSRange)r to:(NSAttributedString *)text {
    if (![self shouldChangeTextInRange:r replacementString:text.string]) return NO;
    [self.textStorage replaceCharactersInRange:r withAttributedString:text];
    [self dress:NSMakeRange(r.location, text.length)];
    [self didChangeText];
    return YES;
}

- (void)mark:(NSRange)r with:(void (^)(NSTextStorage *))what {
    if (!r.length || ![self shouldChangeTextInRange:r replacementString:nil]) return;
    [self.textStorage beginEditing];
    what(self.textStorage);
    [self.textStorage endEditing];
    [self dress:r];
    [self didChangeText];
}

- (void)make:(NSInteger)kind level:(NSInteger)level {
    NSRange sel = self.selectedRange, all = [self around:sel];
    BOOL tail = [self inTail:NSMaxRange(sel)];
    if (tail) { self.tailKind = kind; self.tailLevel = level; }
    [self mark:all with:^(NSTextStorage *t) { [t addAttributes:@{ KindKey: @(kind), LevelKey: @(level) } range:all]; }];
    self.selectedRange = sel;
    [self settle];
    self.needsDisplay = YES;
}

- (void)toggle:(NSString *)key {
    BOOL on = ![self all:key];
    NSRange r = self.selectedRange;
    if (r.length) {
        [self mark:r with:^(NSTextStorage *t) { if (on) [t addAttribute:key value:@YES range:r]; else [t removeAttribute:key range:r]; }];
        self.selectedRange = r;
        [self settle];
        return;
    }
    NSDictionary *a = self.typingAttributes;
    self.typingAttributes = [self lookOf:[a[KindKey] integerValue] level:[a[LevelKey] integerValue] bold:[key isEqualToString:BoldKey] ? on : a[BoldKey] != nil italic:[key isEqualToString:ItalicKey] ? on : a[ItalicKey] != nil link:nil];
    [self tell];
}

// 1 to 8 switch the kind of the paragraphs, 0 makes them plain, 16 is bold and 32 italic.
- (void)perform:(uint32_t)what {
    if (what == 16) { [self toggle:BoldKey]; return; }
    if (what == 32) { [self toggle:ItalicKey]; return; }
    if (what > Done) return;
    NSInteger now = [self kindAt:self.selectedRange.location];
    NSInteger kind = now == (NSInteger)what || (what == Todo && now == Done) ? Plain : (NSInteger)what;
    [self make:kind level:IsList(kind) && IsList(now) ? [self levelAt:self.selectedRange.location] : 0];
}

- (void)link:(NSString *)text {
    NSRange r = self.selectedRange, old;
    if (!r.length && [self linkHere:&old]) r = old;
    NSURL *u = SafeLink(text);
    if (!r.length) {
        if (!u) return;
        NSString *name = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSDictionary *a = @{ KindKey: @([self kindAt:r.location]), LevelKey: @([self levelAt:r.location]), NSLinkAttributeName: u };
        if ([self change:r to:[[NSAttributedString alloc] initWithString:name attributes:a]]) self.selectedRange = NSMakeRange(r.location + name.length, 0);
        return;
    }
    [self mark:r with:^(NSTextStorage *t) { if (u) [t addAttribute:NSLinkAttributeName value:u range:r]; else [t removeAttribute:NSLinkAttributeName range:r]; }];
    self.selectedRange = NSMakeRange(NSMaxRange(r), 0);
    [self settle];
}

- (void)insertNewline:(id)sender {
    NSRange r = self.selectedRange;
    NSInteger kind = [self kindAt:r.location], level = [self levelAt:r.location];
    NSRange p = [self around:NSMakeRange(r.location, 0)];
    BOOL empty = ![[self.string substringWithRange:p] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length;
    // Return in an empty line ends the list.
    if (!r.length && empty && kind != Plain) { if (level > 0) [self make:kind level:level - 1]; else [self make:Plain level:0]; return; }
    NSUInteger body = NSMaxRange(p) - ([[self.string substringWithRange:p] hasSuffix:@"\n"] ? 1 : 0);
    BOOL atEnd = NSMaxRange(r) >= body;
    if (![self change:r to:[[NSAttributedString alloc] initWithString:@"\n" attributes:@{ KindKey: @(kind), LevelKey: @(level) }]]) return;
    self.selectedRange = NSMakeRange(r.location + 1, 0);
    NSInteger next = kind == Done ? Todo : atEnd && kind >= Big && kind <= Small ? Plain : kind;
    if ([self inTail:r.location + 1]) { self.tailKind = next; self.tailLevel = level; }
    else if (next != kind && atEnd == NO) [self make:next level:level];
    [self settle];
    [self scrollRangeToVisible:self.selectedRange];
}

- (void)insertLineBreak:(id)sender { [self insertNewline:sender]; }

- (void)deleteBackward:(id)sender {
    NSRange r = self.selectedRange;
    NSInteger kind = [self kindAt:r.location], level = [self levelAt:r.location];
    if (!r.length && kind != Plain && r.location == [self around:r].location) { if (level > 0) [self make:kind level:level - 1]; else [self make:Plain level:0]; return; }
    [super deleteBackward:sender];
}

- (void)insertTab:(id)sender { [self move:1]; }
- (void)insertBacktab:(id)sender { [self move:-1]; }

// Tab moves a line of a list to the right. Anywhere else it leaves the note, so the keyboard is never caught in it.
- (void)move:(NSInteger)by {
    NSInteger kind = [self kindAt:self.selectedRange.location], level = [self levelAt:self.selectedRange.location];
    if (IsList(kind) && (by > 0 || level > 0)) { [self make:kind level:Clamp(level + by, Deepest)]; return; }
    self.left = by > 0 ? 1 : 2;
    [self goHome];
}

- (void)goHome {
    if (self.window.firstResponder == self) [self.window makeFirstResponder:self.home];
    [self tell];
}

- (void)cancelOperation:(id)sender { self.left = 3; [self goHome]; }
- (void)complete:(id)sender { [self cancelOperation:sender]; }

// "# " and the like at the beginning of a line format it.
- (void)insertText:(id)text replacementRange:(NSRange)where {
    NSString *s = [text isKindOfClass:NSAttributedString.class] ? [text string] : text;
    NSRange r = self.selectedRange, p = [self around:NSMakeRange(r.location, 0)];
    if ([s isEqualToString:@" "] && !r.length && r.location > p.location && r.location - p.location <= 3 && [self kindAt:r.location] == Plain) {
        NSString *begin = [self.string substringWithRange:NSMakeRange(p.location, r.location - p.location)];
        NSNumber *kind = @{ @"#": @(Big), @"##": @(Middle), @"###": @(Small), @">": @(Quote), @"-": @(Bullet), @"*": @(Bullet), @"1.": @(Number), @"[]": @(Todo), @"[ ]": @(Todo), @"[x]": @(Done) }[begin];
        if (kind) {
            BOOL only = NSMaxRange(p) == r.location;
            if (![self change:NSMakeRange(p.location, begin.length) to:[NSAttributedString new]]) return;
            self.selectedRange = NSMakeRange(p.location, 0);
            if (only) { self.tailKind = Plain; self.tailLevel = 0; }
            [self make:kind.integerValue level:0];
            return;
        }
    }
    [super insertText:text replacementRange:where];
}

- (BOOL)performKeyEquivalent:(NSEvent *)e {
    if (self.window.firstResponder != self) return [super performKeyEquivalent:e];
    NSEventModifierFlags f = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption | NSEventModifierFlagControl);
    if (f != NSEventModifierFlagCommand) return [super performKeyEquivalent:e];
    NSString *c = e.charactersIgnoringModifiers.lowercaseString;
    if ([c isEqualToString:@"b"]) { [self toggle:BoldKey]; return YES; }
    if ([c isEqualToString:@"i"]) { [self toggle:ItalicKey]; return YES; }
    if ([c isEqualToString:@"k"]) { self.left = 4; [self goHome]; return YES; }
    if ([c isEqualToString:@"\r"]) { [self tick:self.selectedRange.location]; return YES; }
    return [super performKeyEquivalent:e];
}

- (void)tick:(NSUInteger)at {
    NSInteger kind = [self kindAt:at];
    if (kind != Todo && kind != Done) return;
    NSRange sel = self.selectedRange;
    self.selectedRange = NSMakeRange(at, 0);
    [self make:kind == Todo ? Done : Todo level:[self levelAt:at]];
    self.selectedRange = sel;
}

- (BOOL)textView:(NSTextView *)v clickedOnLink:(id)link atIndex:(NSUInteger)at {
    NSURL *u = SafeLink([link isKindOfClass:NSURL.class] ? [link absoluteString] : link);
    if (u) [NSWorkspace.sharedWorkspace openURL:u];
    return YES;
}

#pragma mark The clipboard

- (NSArray<NSPasteboardType> *)writablePasteboardTypes { return @[ OwnType, NSPasteboardTypeHTML, NSPasteboardTypeString ]; }
- (NSArray<NSPasteboardType> *)readablePasteboardTypes { return @[ OwnType, NSPasteboardTypeHTML, NSPasteboardTypeRTF, NSPasteboardTypeString ]; }

- (BOOL)writeSelectionToPasteboard:(NSPasteboard *)p types:(NSArray<NSPasteboardType> *)types {
    NSRange r = self.selectedRange;
    if (!r.length) return NO;
    NSAttributedString *t = [self.textStorage attributedSubstringFromRange:r];
    [p declareTypes:self.writablePasteboardTypes owner:nil];
    [p setString:ToMarkdown(t) forType:OwnType];
    [p setString:ToHTML(t) forType:NSPasteboardTypeHTML];
    return [p setString:t.string forType:NSPasteboardTypeString];
}

- (BOOL)readSelectionFromPasteboard:(NSPasteboard *)p type:(NSPasteboardType)type {
    NSString *best = [p availableTypeFromArray:self.readablePasteboardTypes];
    NSMutableAttributedString *t = nil;
    if ([best isEqualToString:OwnType]) t = FromMarkdown([p stringForType:best] ?: @"");
    else if ([best isEqualToString:NSPasteboardTypeHTML]) t = FromHTML([p stringForType:best] ?: @"");
    else if ([best isEqualToString:NSPasteboardTypeRTF]) t = FromRich([[NSAttributedString alloc] initWithRTF:[p dataForType:best] ?: [NSData data] documentAttributes:NULL] ?: [NSAttributedString new]);
    if (!t.length) t = FromPlain([p stringForType:NSPasteboardTypeString] ?: @"");
    // A web address over selected words makes them a link.
    NSString *only = t.string;
    if (self.selectedRange.length && [only hasPrefix:@"http"] && [only rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location == NSNotFound && SafeLink(only)) { [self link:only]; return YES; }
    return [self put:t];
}

- (BOOL)put:(NSMutableAttributedString *)t {
    if (!t.length) return NO;
    NSRange r = self.selectedRange, p = [self around:NSMakeRange(r.location, 0)];
    BOOL one = [t.string rangeOfString:@"\n"].location == NSNotFound;
    BOOL empty = p.length == 0 || [[self.string substringWithRange:p] isEqualToString:@"\n"];
    NSInteger kind = [self kindAt:r.location], level = [self levelAt:r.location];
    // Inside a line, the first pasted paragraph becomes a part of it. So does a plain one in an empty line of a list.
    if (!empty || (one && Value(t, KindKey, 0) == Plain)) {
        NSRange first = [t.string paragraphRangeForRange:NSMakeRange(0, 0)];
        [t addAttributes:@{ KindKey: @(kind), LevelKey: @(level) } range:first];
    }
    if (![self change:r to:t]) return NO;
    self.selectedRange = NSMakeRange(r.location + t.length, 0);
    [self settle];
    [self scrollRangeToVisible:self.selectedRange];
    return YES;
}

#pragma mark Bullets, numbers, boxes and bars

// Calls `each` for every paragraph that has a mark: its kind, number, the left edge of its text, its first base line, and top and bottom.
- (void)marks:(void (^)(NSUInteger at, NSInteger kind, NSInteger level, NSInteger number, CGFloat x, CGFloat base, CGFloat top, CGFloat bottom))each {
    NSLayoutManager *l = self.layoutManager;
    NSTextStorage *t = self.textStorage;
    NSPoint o = self.textContainerOrigin;
    __block NSMutableArray<NSNumber *> *counts = [@[ @0, @0, @0, @0, @0 ] mutableCopy];
    NSInteger (^count)(NSInteger, NSInteger) = ^NSInteger(NSInteger kind, NSInteger level) {
        for (NSInteger k = IsList(kind) ? level + 1 : 0; k <= Deepest; k++) counts[k] = @0;
        if (IsList(kind)) counts[level] = kind == Number ? @(counts[level].integerValue + 1) : @0;
        return IsList(kind) ? counts[level].integerValue : 0;
    };
    Paragraphs(t.string, ^(NSRange r, NSRange whole) {
        NSInteger kind = Clamp(Value(t, KindKey, whole.location), Done), level = Clamp(Value(t, LevelKey, whole.location), Deepest);
        NSInteger number = count(kind, level);
        if (kind < Quote) return;
        NSRange g = [l glyphRangeForCharacterRange:whole actualCharacterRange:NULL];
        if (!g.length) return;
        NSRect first = [l lineFragmentRectForGlyphAtIndex:g.location effectiveRange:NULL], last = [l lineFragmentRectForGlyphAtIndex:NSMaxRange(g) - 1 effectiveRange:NULL];
        CGFloat base = NSMinY(first) + [l locationForGlyphAtIndex:g.location].y;
        CGFloat before = whole.location ? [[t attribute:NSParagraphStyleAttributeName atIndex:whole.location effectiveRange:NULL] paragraphSpacingBefore] : 0;
        each(whole.location, kind, level, number, o.x + (kind == Quote ? 16 : Step * (level + 1)), o.y + base, o.y + NSMinY(first) + before, o.y + NSMaxY(last));
    });
    if (![self inTail:t.length] || self.tailKind < Quote) return;
    NSRect e = l.extraLineFragmentRect;
    CGFloat base = NSMinY(e) + self.plain.ascender * self.size / self.plain.pointSize;
    each(t.length, self.tailKind, self.tailLevel, count(self.tailKind, self.tailLevel), o.x + (self.tailKind == Quote ? 16 : Step * (self.tailLevel + 1)), o.y + base, o.y + NSMinY(e), o.y + NSMinY(e) + self.size * 1.4);
}

- (void)drawViewBackgroundInRect:(NSRect)rect {
    [super drawViewBackgroundInRect:rect];
    [self.layoutManager ensureLayoutForTextContainer:self.textContainer];
    CGFloat mid = self.size * 0.35;
    if (!self.string.length && self.tailKind == Plain && self.hintText) {
        NSFont *f = [NSFont fontWithDescriptor:self.plain.fontDescriptor size:self.size] ?: self.plain;
        NSPoint o = self.textContainerOrigin;
        [self.hintText drawWithRect:NSMakeRect(o.x, o.y, self.bounds.size.width - 2 * o.x, 100) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: self.inks[1] } context:nil];
    }
    [self marks:^(NSUInteger at, NSInteger kind, NSInteger level, NSInteger number, CGFloat x, CGFloat base, CGFloat top, CGFloat bottom) {
        if (bottom < NSMinY(rect) || top > NSMaxY(rect)) return;
        NSColor *text = self.inks[0], *quiet = self.inks[1], *accent = self.inks[2];
        if (kind == Quote) { [accent setFill]; NSRectFill(NSMakeRect(x - 16, top, 3, bottom - top)); return; }
        if (kind == Bullet) {
            NSRect r = NSMakeRect(x - 15, base - mid - 2.5, 5, 5);
            [accent setFill];
            [accent setStroke];
            NSBezierPath *b = level % 2 ? [NSBezierPath bezierPathWithOvalInRect:NSInsetRect(r, 0.5, 0.5)] : [NSBezierPath bezierPathWithOvalInRect:r];
            if (level % 2) [b stroke]; else [b fill];
            return;
        }
        if (kind == Number) {
            NSFont *f = [NSFont fontWithDescriptor:self.plain.fontDescriptor size:self.size] ?: self.plain;
            NSAttributedString *n = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%ld.", (long)number] attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: quiet }];
            [n drawWithRect:NSMakeRect(x - 6 - n.size.width, base, 60, 0) options:0 context:nil];
            return;
        }
        NSRect r = [self boxAt:x base:base];
        if (kind == Done) { [accent setFill]; NSRectFill(r); } else { [quiet setFill]; NSFrameRectWithWidth(r, 1.5); }
        if (kind == Done) {
            NSBezierPath *b = [NSBezierPath bezierPath];
            [b moveToPoint:NSMakePoint(NSMinX(r) + 3, NSMinY(r) + 7)];
            [b lineToPoint:NSMakePoint(NSMinX(r) + 5.7, NSMinY(r) + 9.7)];
            [b lineToPoint:NSMakePoint(NSMinX(r) + 10.2, NSMinY(r) + 3.6)];
            b.lineWidth = 1.8;
            [self.inks[3] setStroke];
            [b stroke];
        }
        (void)text;
    }];
}

- (NSRect)boxAt:(CGFloat)x base:(CGFloat)base { return NSMakeRect(round(x - 20), round(base - self.size * 0.35 - 6.5), 13, 13); }

- (void)mouseDown:(NSEvent *)e {
    NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
    __block NSUInteger hit = NSNotFound;
    [self marks:^(NSUInteger at, NSInteger kind, NSInteger level, NSInteger number, CGFloat x, CGFloat base, CGFloat top, CGFloat bottom) {
        if (kind >= Todo && NSPointInRect(p, NSInsetRect([self boxAt:x base:base], -4, -4))) hit = at;
    }];
    if (hit == NSNotFound) { [super mouseDown:e]; return; }
    [self tick:hit];
}

- (BOOL)becomeFirstResponder { BOOL yes = [super becomeFirstResponder]; dispatch_async(dispatch_get_main_queue(), ^{ [self tell]; }); return yes; }
- (BOOL)resignFirstResponder { BOOL yes = [super resignFirstResponder]; dispatch_async(dispatch_get_main_queue(), ^{ [self tell]; }); return yes; }

// VoiceOver says what is only drawn.
- (NSAttributedString *)accessibilityAttributedStringForRange:(NSRange)r {
    NSMutableAttributedString *t = [[super accessibilityAttributedStringForRange:r] mutableCopy];
    if (t.length != r.length) return t;
    NSArray *says = @[ @"", @"", @"", @"", @"quote", @"bullet", @"", @"not done", @"done" ];
    [self marks:^(NSUInteger at, NSInteger kind, NSInteger level, NSInteger number, CGFloat x, CGFloat base, CGFloat top, CGFloat bottom) {
        if (!NSLocationInRange(at, r)) return;
        NSString *s = kind == Number ? [NSString stringWithFormat:@"%ld.", (long)number] : says[kind];
        [t addAttribute:NSAccessibilityListItemPrefixTextAttribute value:[[NSAttributedString alloc] initWithString:s] range:NSMakeRange(at - r.location, 1)];
    }];
    return t;
}
@end

#pragma mark Called from Blood

static NavNote *g_note;
static NSScrollView *g_place;

static NSString *Str(const uint8_t *text, size_t length) { return [[NSString alloc] initWithBytes:text length:length encoding:NSUTF8StringEncoding] ?: @""; }

// Copies as much as fits, and returns how long the whole text is.
static uint64_t Give(NSString *s, uint8_t *into, size_t room) {
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    memcpy(into, d.bytes, MIN(d.length, room));
    return d.length;
}

// Puts the editor into the window, hidden. Returns the end of the pipe that has something to read after a change, or -1.
int32_t nav_note_open(uint64_t host) {
    NSWindow *w = (__bridge NSWindow *)blood_mac_nswindow(host);
    int ends[2];
    if (!w || g_note || pipe(ends) != 0) return -1;
    for (int i = 0; i < 2; i++) {
        fcntl(ends[i], F_SETFL, O_NONBLOCK);
        fcntl(ends[i], F_SETFD, FD_CLOEXEC);
    }
    g_note = [NavNote make];
    g_note.wake = ends[1];
    g_note.home = w.firstResponder;
    g_place = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    g_place.drawsBackground = NO;
    g_place.hasVerticalScroller = YES;
    g_place.autohidesScrollers = YES;
    g_place.scrollerStyle = NSScrollerStyleOverlay;
    g_place.documentView = g_note;
    g_place.hidden = YES;
    // While an edge of the window is dragged, it stays at the right until Blood has drawn again.
    g_place.autoresizingMask = NSViewMinXMargin | NSViewHeightSizable;
    [w.contentView addSubview:g_place];
    return ends[0];
}

// Blood measures from the top left, AppKit from the bottom left.
void nav_note_place(float x, float y, float w, float h, uint32_t visible) {
    if (!g_place) return;
    NSRect r = NSMakeRect(x, g_place.superview.bounds.size.height - y - h, w, h);
    if (visible && !NSEqualRects(g_place.frame, r)) g_place.frame = r;
    if (g_place.hidden != (visible == 0)) {
        if (!visible) [g_note goHome];
        g_place.hidden = visible == 0;
    }
}

// The fonts and colours of a theme. `files` has one path per line: plain, strong and title.
// The colours are text, quiet text, accent, text on the accent, and the ground.
void nav_note_look(const uint8_t *files, size_t length, const uint32_t *inks, size_t many, float size, uint32_t dark) {
    if (!g_note || many < 5) return;
    NSArray *paths = [Str(files, length) componentsSeparatedByString:@"\n"];
    NSMutableArray<NSFont *> *fonts = [NSMutableArray array];
    for (NSString *p in paths) {
        NSArray *found = CFBridgingRelease(CTFontManagerCreateFontDescriptorsFromURL((__bridge CFURLRef)[NSURL fileURLWithPath:p]));
        [fonts addObject:(found.count ? [NSFont fontWithDescriptor:found[0] size:size] : nil) ?: [NSFont systemFontOfSize:size]];
    }
    if (fonts.count < 3) return;
    NSMutableArray<NSColor *> *colours = [NSMutableArray array];
    for (size_t i = 0; i < 5; i++) [colours addObject:[NSColor colorWithSRGBRed:(inks[i] >> 16 & 255) / 255.0 green:(inks[i] >> 8 & 255) / 255.0 blue:(inks[i] & 255) / 255.0 alpha:1]];
    g_note.plain = fonts[0];
    g_note.strong = fonts[1];
    g_note.title = fonts[2];
    g_note.size = size;
    g_note.inks = colours;
    g_note.linkTextAttributes = @{ NSForegroundColorAttributeName: colours[2], NSCursorAttributeName: NSCursor.pointingHandCursor };
    g_note.insertionPointColor = colours[2];
    g_note.selectedTextAttributes = @{ NSBackgroundColorAttributeName: [colours[4] blendedColorWithFraction:0.35 ofColor:colours[2]] };
    g_place.appearance = [NSAppearance appearanceNamed:dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    [g_note dress:NSMakeRange(0, g_note.string.length)];
    [g_note settle];
    g_note.needsDisplay = YES;
}

void nav_note_show(const uint8_t *text, size_t length, const uint8_t *hint, size_t hint_length) {
    [g_note hint:Str(hint, hint_length)];
    [g_note load:Str(text, length)];
}

// Whether something was written since the last nav_note_read.
uint32_t nav_note_changed(void) { return g_note.changed; }

uint64_t nav_note_read(uint8_t *into, size_t room) {
    if (!g_note) return 0;
    uint64_t n = Give(ToMarkdown(g_note.textStorage), into, room);
    if (n <= room) g_note.changed = NO;
    return n;
}

void nav_note_perform(uint32_t what) { [g_note perform:what]; }
void nav_note_link(const uint8_t *text, size_t length) { [g_note link:Str(text, length)]; }

// The address of the link at the cursor.
uint64_t nav_note_address(uint8_t *into, size_t room) {
    id l = [g_note linkHere:NULL];
    return l ? Give([l isKindOfClass:NSURL.class] ? [l absoluteString] : l, into, room) : 0;
}

// The kind of the paragraph, and bits for bold (16), italic (32), link (64), keyboard (128) and selection (256).
uint32_t nav_note_state(void) { return g_note ? [g_note state] : 0; }

// How the keyboard left the note since the last call: 1 with Tab, 2 with Shift-Tab, 3 with Escape, 4 to enter a link.
uint32_t nav_note_left(void) { uint32_t l = g_note.left; g_note.left = 0; return l; }

void nav_note_focus(uint32_t on) {
    if (!g_note || g_place.hidden) return;
    if (on) [g_note.window makeFirstResponder:g_note]; else [g_note goHome];
}

// Empties the pipe.
void nav_note_heard(int32_t end) { char c[64]; while (read(end, c, sizeof c) > 0) {} }

// For the tests: runs an editor without a window. Each line of the script is a command, and the note that comes out is Markdown.
uint64_t nav_note_try(const uint8_t *script, size_t length, uint8_t *into, size_t room) {
    NavNote *v = [NavNote make];
    v.undo.groupsByEvent = NO;
    NSPasteboard *p = [NSPasteboard pasteboardWithUniqueName];
    for (NSString *l in [Str(script, length) componentsSeparatedByString:@"\n"]) {
        NSRange gap = [l rangeOfString:@" "];
        NSString *verb = gap.length ? [l substringToIndex:gap.location] : l;
        NSString *rest = gap.length ? [[l substringFromIndex:NSMaxRange(gap)] stringByReplacingOccurrencesOfString:@"¶" withString:@"\n"] : @"";
        BOOL undo = [verb isEqualToString:@"undo"] || [verb isEqualToString:@"redo"];
        if (!undo) [v.undo beginUndoGrouping];
        if ([verb isEqualToString:@"load"]) { [v.undo endUndoGrouping]; [v load:rest]; continue; }
        // One letter after the other, as a person types.
        if ([verb isEqualToString:@"type"]) [rest enumerateSubstringsInRange:NSMakeRange(0, rest.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *c, NSRange a, NSRange b, BOOL *stop) {
            if ([c isEqualToString:@"\n"]) [v insertNewline:nil]; else [v insertText:c replacementRange:NSMakeRange(NSNotFound, 0)];
        }];
        if ([verb isEqualToString:@"back"]) for (NSInteger i = 0; i < MAX(1, rest.integerValue); i++) [v deleteBackward:nil];
        if ([verb isEqualToString:@"tab"]) [v insertTab:nil];
        if ([verb isEqualToString:@"backtab"]) [v insertBacktab:nil];
        if ([verb isEqualToString:@"do"]) [v perform:(uint32_t)rest.integerValue];
        if ([verb isEqualToString:@"link"]) [v link:rest];
        if ([verb isEqualToString:@"tick"]) [v tick:v.selectedRange.location];
        if ([verb isEqualToString:@"select"]) { NSArray *n = [rest componentsSeparatedByString:@" "]; v.selectedRange = NSMakeRange([n[0] integerValue], [n[1] integerValue]); }
        if ([verb isEqualToString:@"copy"]) [v writeSelectionToPasteboard:p types:v.writablePasteboardTypes];
        if ([verb isEqualToString:@"copyhtml"]) { NSString *h = ToHTML([v.textStorage attributedSubstringFromRange:v.selectedRange]); [p clearContents]; [p setString:h forType:NSPasteboardTypeHTML]; }
        if ([verb isEqualToString:@"html"]) { [p clearContents]; [p setString:rest forType:NSPasteboardTypeHTML]; [v readSelectionFromPasteboard:p type:NSPasteboardTypeHTML]; }
        if ([verb isEqualToString:@"rtf"]) { [p clearContents]; [p setData:[rest dataUsingEncoding:NSUTF8StringEncoding] forType:NSPasteboardTypeRTF]; [v readSelectionFromPasteboard:p type:NSPasteboardTypeRTF]; }
        if ([verb isEqualToString:@"text"]) { [p clearContents]; [p setString:rest forType:NSPasteboardTypeString]; [v readSelectionFromPasteboard:p type:NSPasteboardTypeString]; }
        if ([verb isEqualToString:@"paste"]) [v readSelectionFromPasteboard:p type:OwnType];
        if (!undo) [v.undo endUndoGrouping];
        [v breakUndoCoalescing];
        if ([verb isEqualToString:@"undo"]) [v.undo undo];
        if ([verb isEqualToString:@"redo"]) [v.undo redo];
        if ([verb isEqualToString:@"state"]) { [p releaseGlobally]; return Give([NSString stringWithFormat:@"%u", [v state]], into, room); }
    }
    [p releaseGlobally];
    return Give(ToMarkdown(v.textStorage), into, room);
}
