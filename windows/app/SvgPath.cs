using System.Globalization;

namespace Heron.App;

/// <summary>Path data as moves (M), lines (L), curves (C) and ends (Z), each with absolute places.</summary>
public static class SvgPath
{
    public readonly record struct Step(char Kind, double X1, double Y1, double X2, double Y2, double X, double Y);

    public static List<Step> Parse(string data)
    {
        List<Step> steps = [];
        var at = 0;
        double x = 0, y = 0, startX = 0, startY = 0, controlX = 0, controlY = 0;
        char command = 'M', before = ' ';

        void Skip() { while (at < data.Length && (char.IsWhiteSpace(data[at]) || data[at] == ',')) at++; }
        double Number()
        {
            Skip();
            var start = at;
            if (at < data.Length && data[at] is '-' or '+') at++;
            var dot = false;
            // "1.5.5" is 1.5 and .5: a second dot starts a new number.
            while (at < data.Length && (char.IsAsciiDigit(data[at]) || data[at] == '.' && !dot)) dot |= data[at++] == '.';
            return double.Parse(data.AsSpan(start, at - start), NumberStyles.Float, CultureInfo.InvariantCulture);
        }
        // A flag of an arc is one digit, and the next number can follow with no space.
        bool Flag() { Skip(); return data[at++] == '1'; }
        void Curve(double x1, double y1, double x2, double y2, double toX, double toY)
        {
            steps.Add(new('C', x1, y1, x2, y2, toX, toY));
            (x, y) = (toX, toY);
        }

        for (Skip(); at < data.Length; Skip())
        {
            if (char.IsAsciiLetter(data[at])) command = data[at++];
            var relative = char.IsAsciiLetterLower(command);
            var kind = char.ToUpperInvariant(command);
            double X() => Number() + (relative ? x : 0);
            double Y() => Number() + (relative ? y : 0);
            switch (kind)
            {
                case 'M':
                    (x, y) = (X(), Y());
                    (startX, startY) = (x, y);
                    steps.Add(new('M', 0, 0, 0, 0, x, y));
                    // More places after a move are lines.
                    command = relative ? 'l' : 'L';
                    break;
                case 'L': (x, y) = (X(), Y()); steps.Add(new('L', 0, 0, 0, 0, x, y)); break;
                case 'H': x = X(); steps.Add(new('L', 0, 0, 0, 0, x, y)); break;
                case 'V': y = Y(); steps.Add(new('L', 0, 0, 0, 0, x, y)); break;
                case 'C' or 'S':
                {
                    var (x1, y1) = kind == 'C' ? (X(), Y()) : before is 'C' or 'S' ? (2 * x - controlX, 2 * y - controlY) : (x, y);
                    var (x2, y2) = (X(), Y());
                    (controlX, controlY) = (x2, y2);
                    Curve(x1, y1, x2, y2, X(), Y());
                    break;
                }
                case 'Q':
                {
                    var (cx, cy) = (X(), Y());
                    var (toX, toY) = (X(), Y());
                    Curve(x + (cx - x) * 2 / 3, y + (cy - y) * 2 / 3, toX + (cx - toX) * 2 / 3, toY + (cy - toY) * 2 / 3, toX, toY);
                    break;
                }
                case 'A':
                {
                    double rx = Number(), ry = Number(), turn = Number();
                    bool large = Flag(), sweep = Flag();
                    Arc(rx, ry, turn * Math.PI / 180, large, sweep, X(), Y());
                    break;
                }
                case 'Z': (x, y) = (startX, startY); steps.Add(new('Z', 0, 0, 0, 0, x, y)); break;
                default: throw new FormatException($"'{command}' in path data");
            }
            before = kind;
        }
        return steps;

        // SVG 1.1, F.6.5: the centre of the arc from its two ends, then one curve for each quarter.
        void Arc(double rx, double ry, double turn, bool large, bool sweep, double toX, double toY)
        {
            if (rx == 0 || ry == 0 || (x, y) == (toX, toY)) { (x, y) = (toX, toY); steps.Add(new('L', 0, 0, 0, 0, x, y)); return; }
            double cos = Math.Cos(turn), sin = Math.Sin(turn);
            double halfX = (x - toX) / 2, halfY = (y - toY) / 2;
            double px = cos * halfX + sin * halfY, py = cos * halfY - sin * halfX;
            var grow = Math.Sqrt(Math.Max(1, px * px / (rx * rx) + py * py / (ry * ry)));
            (rx, ry) = (rx * grow, ry * grow);
            double under = rx * rx * py * py + ry * ry * px * px;
            var factor = Math.Sqrt(Math.Max(0, (rx * rx * ry * ry - under) / under)) * (large == sweep ? -1 : 1);
            double qx = factor * rx * py / ry, qy = -factor * ry * px / rx;
            double cx = cos * qx - sin * qy + (x + toX) / 2, cy = sin * qx + cos * qy + (y + toY) / 2;
            var from = Math.Atan2((py - qy) / ry, (px - qx) / rx);
            var angle = Math.Atan2((-py - qy) / ry, (-px - qx) / rx) - from;
            if (sweep && angle < 0) angle += 2 * Math.PI;
            if (!sweep && angle > 0) angle -= 2 * Math.PI;
            var parts = (int)Math.Ceiling(Math.Abs(angle) / (Math.PI / 2) - 1e-9);
            var step = angle / parts;
            var pull = 4.0 / 3 * Math.Tan(step / 4);
            (double, double) On(double ax, double ay) => (cx + cos * rx * ax - sin * ry * ay, cy + sin * rx * ax + cos * ry * ay);
            for (var i = 0; i < parts; i++)
            {
                double a = from + i * step, b = a + step;
                var (x1, y1) = On(Math.Cos(a) - pull * Math.Sin(a), Math.Sin(a) + pull * Math.Cos(a));
                var (x2, y2) = On(Math.Cos(b) + pull * Math.Sin(b), Math.Sin(b) - pull * Math.Cos(b));
                var (endX, endY) = i == parts - 1 ? (toX, toY) : On(Math.Cos(b), Math.Sin(b));
                Curve(x1, y1, x2, y2, endX, endY);
            }
        }
    }
}
