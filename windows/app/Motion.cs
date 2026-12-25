using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Windows.UI.ViewManagement;

namespace Heron.App;

/// <summary>Every curve and delay that Heron moves with; they are those of the Mac's Motion. Nothing moves when
/// the user turned the animation effects of Windows off.</summary>
static class Motion
{
    static readonly UISettings windows = new();

    /// <summary>How much smaller the number and the icon of a tile are under the pointer.</summary>
    public const double Rest = 1 / 1.14;

    /// <summary>Quick out, soft landing.</summary>
    static KeySpline Settle => new() { ControlPoint1 = new(0.2, 0.8), ControlPoint2 = new(0.2, 1) };
    static KeySpline Ease => new() { ControlPoint1 = new(0.25, 0.1), ControlPoint2 = new(0.25, 1) };

    public static void Fade(UIElement element, bool shown, double seconds = 0.3, double delay = 0) =>
        Run(element, "Opacity", null, shown ? 1 : 0, seconds, delay, Ease);

    /// <summary>The readout of a chart comes up under the pointer.</summary>
    public static void TipIn(UIElement mark, CompositeTransform tip)
    {
        const double seconds = 0.18;
        Run(mark, "Opacity", 0, 1, seconds, 0, Settle);
        Run(tip, "TranslateY", 4, 0, seconds, 0, Settle);
        Run(tip, "ScaleX", 0.96, 1, seconds, 0, Settle);
        Run(tip, "ScaleY", 0.96, 1, seconds, 0, Settle);
    }

    public static void Scale(CompositeTransform transform, double to, double seconds = 0.5)
    {
        Run(transform, "ScaleX", null, to, seconds, 0, Settle);
        Run(transform, "ScaleY", null, to, seconds, 0, Settle);
    }

    public static void Widen(CompositeTransform transform, double to) => Run(transform, "ScaleX", null, to, 0.55, 0, Settle);

    /// <summary>Gives an element a transform that starts from a place in it: 0 is left or top, 1 is right or bottom.</summary>
    public static CompositeTransform Transform(this UIElement element, double x, double y)
    {
        var transform = new CompositeTransform();
        element.RenderTransformOrigin = new(x, y);
        element.RenderTransform = transform;
        return transform;
    }

    /// <summary>Tells when the pointer comes and goes. An element that leaves the window loses the pointer too.</summary>
    public static void OnHover(this FrameworkElement element, Action<bool> hover)
    {
        var inside = false;
        void Set(bool now) { if (inside != now) hover(inside = now); }
        // windows/snap has no pointer: it calls this one.
        element.Tag = (Action<bool>)Set;
        element.PointerEntered += (_, _) => Set(true);
        element.PointerExited += (_, _) => Set(false);
        element.PointerCanceled += (_, _) => Set(false);
        element.Unloaded += (_, _) => Set(false);
    }

    /// <summary>A new animation takes over from the one before it, from where that one is.</summary>
    static void Run(DependencyObject target, string property, double? from, double to, double seconds, double delay, KeySpline curve)
    {
        if (!windows.AnimationsEnabled) (from, seconds, delay) = (null, 0, 0);
        var frames = new DoubleAnimationUsingKeyFrames { BeginTime = TimeSpan.FromSeconds(delay) };
        if (from is { } start) frames.KeyFrames.Add(new DiscreteDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = start });
        frames.KeyFrames.Add(seconds > 0
            ? new SplineDoubleKeyFrame { KeyTime = TimeSpan.FromSeconds(seconds), Value = to, KeySpline = curve }
            : new DiscreteDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = to });
        Storyboard.SetTarget(frames, target);
        Storyboard.SetTargetProperty(frames, property);
        var story = new Storyboard();
        story.Children.Add(frames);
        story.Begin();
    }
}
