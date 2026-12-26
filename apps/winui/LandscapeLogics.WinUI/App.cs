using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;
using Microsoft.Windows.AppLifecycle;
using Windows.ApplicationModel.Activation;

namespace LandscapeLogics;

/// <summary>
/// The application. The UI is built in C# (no XAML files), so the app supplies WinUI's control metadata itself
/// (IXamlMetadataProvider) — the job XAML's generated code would otherwise do.
/// </summary>
public sealed class App : Application, IXamlMetadataProvider
{
    private readonly XamlControlsXamlMetaDataProvider _controlsMetadata = new();
    private MainWindow? _window;

    public static new App? Current { get; private set; }

    public App()
    {
        Current = this;
        UnhandledException += (_, e) =>
        {
            Log.Error("Unhandled exception", e.Exception);
            e.Handled = true;
        };
    }

    protected override void OnLaunched(Microsoft.UI.Xaml.LaunchActivatedEventArgs args)
    {
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        try { NativeThemes.Initialize(Resources); }
        catch (Exception e) { Log.Error("Installing the theme resources failed", e); }
        Services.FileAssociations.Ensure();
        _window = new MainWindow();
        _window.Activate();
    }

    /// <summary>Another launch of Landscape Logics (for example a double-clicked .landscapelogics) was handed to this one.</summary>
    internal void OnRedirectedActivation(AppActivationArguments e)
    {
        string? path = null;
        if (e.Kind == ExtendedActivationKind.Launch && e.Data is ILaunchActivatedEventArgs launch)
            path = StartupArgs.FindProjectPath(StartupArgs.SplitCommandLine(launch.Arguments ?? ""));
        else if (e.Kind == ExtendedActivationKind.File && e.Data is IFileActivatedEventArgs file)
            path = file.Files.Select(f => f.Path).FirstOrDefault(p => p != null);
        _window?.DispatcherQueue.TryEnqueue(() => _window.BringToFrontAndOpen(path));
    }

    public IXamlType GetXamlType(Type type) => _controlsMetadata.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => _controlsMetadata.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => _controlsMetadata.GetXmlnsDefinitions();
}
