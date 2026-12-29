#import "TideGraph.h"
#import "MenuDrawing.h"

NSColor *tideColor(Section section) {
    if (menuTheme() == ThemeFolio) {
        if (section == Battery) return menuRGB(0x14744e);
        if (section == Sensors) return menuRGB(0xb43326);
        return menuRGB(0xa93a22);
    }
    if (menuTheme() == ThemeTerminal) {
        if (section == Sensors) return menuRGB(0xffb872);
        return primarySeries();
    }
    if (menuTheme() == ThemeOrbit) {
        switch (section) {
        case CPU: return menuRGB(0xd6a3ff);
        case GPU: return menuRGB(0x65e7ff);
        case Memory: return menuRGB(0xff94c3);
        case Network: return menuRGB(0x91b4ff);
        case Battery: return menuRGB(0x78f1c7);
        case Disk: return menuRGB(0xffd182);
        case Sensors: return menuRGB(0xff8b89);
        default: return NSColor.secondaryLabelColor;
        }
    }
    switch (section) {
    case CPU: return menuRGB(0x84bdff);
    case GPU: return menuRGB(0xc5a3ff);
    case Memory: return menuRGB(0x75e3da);
    case Network: return menuRGB(0x80d2ff);
    case Battery: return menuRGB(0x7ee3ab);
    case Disk: return menuRGB(0xffc17c);
    case Sensors: return menuRGB(0xff998c);
    default: return NSColor.secondaryLabelColor;
    }
}

TideDirection tideDirection(Section section, double previous, double current) {
    double delta = current - previous;
    if (!isfinite(delta) || fabs(delta) < (section == Disk ? .001 : .1))
        return TideSteady;
    if (section == Sensors)
        delta = -delta;
    return delta > 0 ? TideGain : TideLoss;
}

NSColor *tideChangeColor(TideDirection direction) {
    switch (direction) {
    case TideGain: return tideColor(Battery);
    case TideLoss: return tideColor(Sensors);
    case TideSteady:
        if (menuTheme() == ThemeFolio) return menuRGB(0x817769);
        if (menuTheme() == ThemeTerminal) return menuRGB(0x719885);
        return menuRGB(0x9cafca);
    }
}

static NSString *series(Section s) {
    switch (s) {
    case CPU: return @"CPU";
    case GPU: return @"GPU";
    case Memory: return @"Memory Pressure";
    case Network: return @"Network";
    case Disk: return @"Free Storage";
    case Sensors: return @"CPU Temperature";
    default: return nil;
    }
}

void drawChargingIntervals(History *history, NSUInteger range, NSTimeInterval time, NSRect chart) {
    NSData *data = [history points:@"Charging" range:range time:time];
    const GraphPoint *points = data.bytes;
    NSUInteger count = data.length / sizeof(GraphPoint);
    NSColor *green = tideColor(Battery);
    for (NSUInteger i = 0; i < count;) {
        if (!(points[i].first > 0)) {
            i++;
            continue;
        }
        NSUInteger start = i;
        while (i < count && points[i].first > 0)
            i++;
        CGFloat left = NSMinX(chart) + round(NSWidth(chart) * start / count);
        CGFloat width = NSMinX(chart) + round(NSWidth(chart) * i / count) - left;
        [[green colorWithAlphaComponent:.13] setFill];
        NSRectFillUsingOperation(NSMakeRect(left, NSMinY(chart), width, NSHeight(chart)),
                                 NSCompositingOperationSourceOver);
        NSRect band = NSMakeRect(left, NSMaxY(chart) + 5, width, 3);
        [green setFill];
        if (width < 18) {
            [[NSBezierPath bezierPathWithRoundedRect:band xRadius:1.5 yRadius:1.5] fill];
            continue;
        }
        CGFloat side = (width - 8) / 2;
        NSRect half = NSMakeRect(left, NSMinY(band), side, 3);
        [[NSBezierPath bezierPathWithRoundedRect:half xRadius:1.5 yRadius:1.5] fill];
        [[NSBezierPath bezierPathWithRoundedRect:NSOffsetRect(half, side + 8, 0) xRadius:1.5 yRadius:1.5] fill];
        NSImage *bolt = [NSImage imageWithSystemSymbolName:@"bolt.fill" accessibilityDescription:nil];
        bolt = [bolt imageWithSymbolConfiguration:
                     [NSImageSymbolConfiguration configurationWithPaletteColors:@[green]]];
        drawMenuIcon(bolt, NSMakeRect(NSMidX(band) - 5, NSMidY(band) - 6, 10, 12));
    }
}

static NSDictionary *axisStyle(void) {
    return @{ NSFontAttributeName:menuFont(10),
              NSForegroundColorAttributeName:[menuInk() colorWithAlphaComponent:.68] };
}

static NSRect drawBatteryScale(NSRect rect, NSArray<NSString *> *labels) {
    rect.size.width -= 32;
    NSDictionary *style = axisStyle();
    for (NSUInteger i = 0; i < labels.count; i++) {
        CGFloat y = NSMaxY(rect) - NSHeight(rect) * i / (labels.count - 1);
        [menuRule() setFill];
        NSRectFillUsingOperation(NSMakeRect(NSMinX(rect), y, NSWidth(rect), .5), NSCompositingOperationSourceOver);
        [labels[i] drawAtPoint:NSMakePoint(NSMaxX(rect) + 5, y - 6) withAttributes:style];
    }
    return rect;
}

void drawScreenOn(NSDictionary<NSNumber *, NSNumber *> *hours, NSTimeInterval time, NSRect rect) {
    NSDictionary *style = axisStyle();
    if (!hours.count) {
        NSString *status = hours ? @"Screen history unavailable" : @"Checking screen history…";
        [status drawAtPoint:NSMakePoint(NSMinX(rect), NSMinY(rect)) withAttributes:style];
        return;
    }
    NSCalendar *calendar = NSCalendar.currentCalendar;
    NSDate *hour;
    [calendar rangeOfUnit:NSCalendarUnitHour startDate:&hour interval:NULL
                  forDate:[NSDate dateWithTimeIntervalSince1970:time]];
    rect.size.height -= 17;
    rect = drawBatteryScale(rect, @[ @"0m", @"30m", @"60m" ]);
    CGFloat step = NSWidth(rect) / 24, bottom = NSMaxY(rect);
    // Align clock hours with the rolling 24-hour level chart, including the partial current hour.
    CGFloat elapsed = (time - hour.timeIntervalSince1970) / 3600;
    for (int i = 0; i < 24; i++) {
        NSDate *date = [hour dateByAddingTimeInterval:(i - 23) * 3600];
        CGFloat x = NSMinX(rect) + (i + 1 - elapsed) * step;
        NSInteger h = [calendar component:NSCalendarUnitHour fromDate:date];
        if (h % 3 == 0)
            [[NSString stringWithFormat:@"%02ld", h] drawAtPoint:NSMakePoint(x, bottom + 4)
                                                   withAttributes:style];
        double seconds = hours[@(llround(date.timeIntervalSince1970))].doubleValue;
        if (seconds > 0) {
            CGFloat barHeight = MAX(1, NSHeight(rect) * seconds / 3600);
            CGFloat width = MIN(step, NSMaxX(rect) - x);
            NSRect bar = NSMakeRect(x + 1, bottom - barHeight, MAX(1, width - 2), barHeight);
            [primarySeries() setFill];
            [[NSBezierPath bezierPathWithRoundedRect:bar xRadius:2 yRadius:2] fill];
        }
    }
}

static void drawCharge(History *history, NSUInteger range, NSTimeInterval time, NSRect rect, BOOL mini) {
    NSUInteger n = mini ? 30 : 96;
    NSData *data = [history chargeBars:n range:range time:time];
    const ChargeBar *bars = data.bytes;
    if (!bars)
        return;
    if (!mini) {
        rect = drawBatteryScale(rect, @[ @"0%", @"50%", @"100%" ]);
        drawChargingIntervals(history, range, time, rect);
    }
    CGFloat pitch = NSWidth(rect) / n;
    double last = NAN;
    for (NSUInteger i = 0; i < n; i++) {
        double level = bars[i].percent;
        TideDirection direction = tideDirection(Battery, last, level);
        last = level;
        if (!isfinite(level))
            continue;
        NSColor *color = mini ? tideColor(Battery) : tideChangeColor(direction);
        if (bars[i].estimated)
            color = [color colorWithAlphaComponent:.58];
        [color setFill];
        CGFloat h = MAX(1, NSHeight(rect) * level / 100);
        CGFloat x = NSMinX(rect) + round(i * pitch);
        CGFloat width = round((i + 1) * pitch) - round(i * pitch) - 1;
        NSRectFillUsingOperation(NSMakeRect(x, NSMaxY(rect) - h, width, h), NSCompositingOperationSourceOver);
    }
}

static void finishPath(NSBezierPath *path, NSRect rect, NSColor *color, BOOL mini) {
    if (!path)
        return;
    if (path.elementCount == 1) {
        NSPoint p = path.currentPoint;
        [color setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(p.x - 2, p.y - 2, 4, 4)] fill];
        return;
    }
    if (!mini && menuTheme() != ThemeFolio && menuTheme() != ThemeTerminal) {
        NSBezierPath *area = [path copy];
        NSPoint start[3];
        [path elementAtIndex:0 associatedPoints:start];
        [area lineToPoint:NSMakePoint(path.currentPoint.x, NSMaxY(rect))];
        [area lineToPoint:NSMakePoint(start[0].x, NSMaxY(rect))];
        [area closePath];
        [NSGraphicsContext saveGraphicsState];
        [area addClip];
        NSGradient *gradient = [[NSGradient alloc] initWithStartingColor:[color colorWithAlphaComponent:.38]
                                                            endingColor:[color colorWithAlphaComponent:.015]];
        [gradient drawFromPoint:rect.origin toPoint:NSMakePoint(NSMinX(rect), NSMaxY(rect)) options:0];
        [NSGraphicsContext restoreGraphicsState];
    }
    [color setStroke];
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    path.lineWidth = menuTheme() == ThemeFolio ? (mini ? 1 : 1.5) : (mini ? 1.25 : 2);
    [path stroke];
}

void drawTideGraph(History *history, Section s, NSUInteger range, NSTimeInterval time,
                   NSRect rect, BOOL mini) {
    if (s == Battery) {
        drawCharge(history, range, time, rect, mini);
        return;
    }
    NSData *data = [history points:series(s) range:range time:time];
    const GraphPoint *points = data.bytes;
    NSUInteger n = data.length / sizeof(GraphPoint);
    if (!n)
        return;
    double values[n], low = INFINITY, high = -INFINITY;
    for (NSUInteger i = 0; i < n; i++) {
        GraphPoint p = points[i];
        values[i] = s == CPU ? p.first + p.second : s == Network ? p.second : p.first;
        low = fmin(low, values[i]);
        high = fmax(high, values[i]);
    }
    if (!isfinite(high))
        return;
    BOOL trend = s == Disk || s == Sensors;
    if (trend) {
        double pad = fmax((high - low) * .16, s == Disk ? .025 : 2);
        low -= pad;
        high += pad;
    } else {
        low = 0;
        high = fmax(s == Network ? 1 : 20, high * 1.12);
    }
    // Orbit uses a column for each measured bucket. The directional trend graphs
    // keep their change colors and gaps even when the other charts use columns.
    if (menuTheme() == ThemeOrbit && !trend) {
        CGFloat pitch = NSWidth(rect) / n;
        [tideColor(s) setFill];
        for (NSUInteger i = 0; i < n; i++) {
            if (!isfinite(values[i]))
                continue;
            CGFloat h = MAX(1, NSHeight(rect) * values[i] / high);
            CGFloat width = MAX(.5, pitch - (mini ? .25 : .5));
            NSRect bar = NSMakeRect(NSMinX(rect) + pitch * i, NSMaxY(rect) - h, width, h);
            NSRectFill(bar);
        }
        return;
    }
    // Sampling is sparser for storage and temperature while the menu is closed.
    // Break the path at longer gaps so sleep never looks like a measured change.
    NSUInteger gap = trend && range == HistoryRecent ? 7 : 2;
    CGFloat dx = (NSWidth(rect) - 4) / (n - 1);
    NSBezierPath *path = nil;
    NSColor *color = tideColor(s);
    NSPoint previous = NSZeroPoint;
    NSUInteger last = 0;
    CGFloat previousSlope = 0;
    TideDirection direction = TideSteady;
    for (NSUInteger i = 0; i < n; i++) {
        if (!isfinite(values[i]))
            continue;
        CGFloat y = NSMaxY(rect) - 2 - (NSHeight(rect) - 4) * (values[i] - low) / (high - low);
        NSPoint p = NSMakePoint(NSMinX(rect) + 2 + i * dx, y);
        BOOL contiguous = path && i - last <= gap;
        TideDirection next = contiguous && trend && !mini
            ? tideDirection(s, values[last], values[i]) : TideSteady;
        if (!contiguous || next != direction) {
            if (!contiguous || path.elementCount > 1)
                finishPath(path, rect, color, mini);
            direction = next;
            if (trend && !mini)
                color = tideChangeColor(next);
            path = [NSBezierPath bezierPath];
            [path moveToPoint:contiguous ? previous : p];
        }
        if (contiguous && menuTheme() == ThemeTerminal) {
            [path lineToPoint:NSMakePoint(p.x, previous.y)];
            [path lineToPoint:p];
        } else if (contiguous) {
            // Monotone tangents keep peaks at measured values, including at color changes.
            CGFloat span = p.x - previous.x, slope = (p.y - previous.y) / span;
            CGFloat endSlope = 0;
            for (NSUInteger j = i + 1; j < n && j - i <= gap; j++) {
                if (!isfinite(values[j]))
                    continue;
                CGFloat nextSlope = (values[i] - values[j]) * (NSHeight(rect) - 4) /
                                    ((high - low) * (j - i) * dx);
                if (slope * nextSlope > 0)
                    endSlope = 2 * slope * nextSlope / (slope + nextSlope);
                break;
            }
            [path curveToPoint:p
                 controlPoint1:NSMakePoint(previous.x + span / 3, previous.y + span * previousSlope / 3)
                 controlPoint2:NSMakePoint(p.x - span / 3, p.y - span * endSlope / 3)];
            previousSlope = endSlope;
        } else {
            previousSlope = 0;
        }
        previous = p;
        last = i;
    }
    finishPath(path, rect, color, mini);
}
