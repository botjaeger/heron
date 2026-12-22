namespace Heron.Core.Tests;

static partial class Cases
{
    static readonly Box Screen = new(0, 0, 1920, 1080);

    static void InsideOf(Box outer, Box inner, string what) => Check.True(
        inner.X >= outer.X && inner.Y >= outer.Y && inner.Right <= outer.Right + 0.01 && inner.Bottom <= outer.Bottom + 0.01, $"{what}: {inner} is not in {outer}");

    public static void R6m_TheOverviewOpensAtTheTaskbarOfEachEdge()
    {
        Check.Equal(new Box(1524, 248, 380, 772), Placement.Overview(new(1800, 1040, 24, 24), Screen, new(0, 0, 1920, 1032), 380, 772, 1), "bottom");
        Check.Equal(new Box(1524, 60, 380, 772), Placement.Overview(new(1800, 10, 24, 24), Screen, new(0, 48, 1920, 1032), 380, 772, 1), "top");
        Check.Equal(new Box(78, 296, 380, 772), Placement.Overview(new(20, 1000, 24, 24), Screen, new(62, 0, 1858, 1080), 380, 772, 1), "left");
        Check.Equal(new Box(1462, 296, 380, 772), Placement.Overview(new(1880, 1000, 24, 24), Screen, new(0, 0, 1858, 1080), 380, 772, 1), "right");
        // The hidden icons open in the middle: the overview is over the icon.
        Check.Equal(800.0, Placement.Overview(new(978, 1040, 24, 24), Screen, new(0, 0, 1920, 1032), 380, 772, 1).X, "over the icon");
        // A taskbar that hides leaves the whole screen free.
        Check.Equal(296.0, Placement.Overview(new(1700, 1040, 24, 24), Screen, Screen, 380, 772, 1).Y, "hidden at the bottom");
        Check.Equal(12.0, Placement.Overview(new(1700, 5, 24, 24), Screen, Screen, 380, 772, 1).Y, "hidden at the top");
    }

    public static void R6m_BothSurfacesStayOnTheirScreenAtEachScale()
    {
        // The main screen, one to the left of it, and one above it: the last two have negative places.
        foreach (var screen in new Box[] { new(0, 0, 3840, 2160), new(-2560, 200, 2560, 1440), new(300, -1080, 1920, 1080), new(0, 0, 1366, 768) })
        {
            foreach (var scale in new[] { 1, 1.25, 1.5, 1.75, 2 })
            {
                var bar = 48 * scale;
                foreach (var (work, icon) in new[]
                {
                    (screen with { Height = screen.Height - bar }, new Box(screen.Right - 150, screen.Bottom - bar, 24, 24)),
                    (screen with { Y = screen.Y + bar, Height = screen.Height - bar }, new Box(screen.Right - 150, screen.Y, 24, 24)),
                    (screen with { X = screen.X + bar, Width = screen.Width - bar }, new Box(screen.X, screen.Bottom - 150, 24, 24)),
                    (screen with { Width = screen.Width - bar }, new Box(screen.Right - bar, screen.Bottom - 150, 24, 24)),
                })
                {
                    var name = $"{screen} at {scale}";
                    var overview = Placement.Overview(icon, screen, work, 380, 772, scale);
                    InsideOf(work, overview, $"overview, {name}");
                    foreach (var card in new[] { overview.Y, overview.Bottom - 40 })
                    {
                        var panel = Placement.Panel(overview, card, work, 320, 600, scale);
                        InsideOf(work, panel, $"panel, {name}");
                        Check.True(panel.Right <= overview.X || panel.X >= overview.Right, $"the panel covers the overview, {name}");
                    }
                }
            }
        }
    }

    public static void R6m_ThePanelIsBesideItsCard()
    {
        var work = new Box(0, 0, 1920, 1032);
        var overview = new Box(1524, 248, 380, 772);
        Check.Equal(new Box(1192, 300, 320, 400), Placement.Panel(overview, 300, work, 320, 400, 1), "at the card");
        Check.Equal(620.0, Placement.Panel(overview, 950, work, 320, 400, 1).Y, "moved up at the bottom");
        Check.Equal(new Box(466, 300, 320, 400), Placement.Panel(overview with { X = 74 }, 300, work, 320, 400, 1), "on the right when the left has no room");
    }
}
