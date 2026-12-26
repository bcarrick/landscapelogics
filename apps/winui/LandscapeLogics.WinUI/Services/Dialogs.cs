using Microsoft.UI.Xaml;
using Microsoft.Windows.Storage.Pickers;

namespace LandscapeLogics.Services;

/// <summary>The Windows Open, Save and folder dialogs (Windows App SDK pickers, which return plain paths).</summary>
public static class Dialogs
{
    public static async Task<string?> SaveFileAsync(Window owner, string suggestedName, List<FileFilter> filters)
    {
        var picker = new FileSavePicker(owner.AppWindow.Id)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
            SuggestedFileName = StripExtension(suggestedName, filters),
        };
        foreach (var f in filters)
            picker.FileTypeChoices.Add(f.Name, f.Extensions.Select(e => "." + e.TrimStart('.')).ToList());
        if (filters.Count == 0)
        {
            var ext = Path.GetExtension(suggestedName);
            picker.FileTypeChoices.Add("File", new List<string> { string.IsNullOrEmpty(ext) ? ".*" : ext });
        }
        if (filters.Count > 0) picker.DefaultFileExtension = "." + filters[0].Extensions[0].TrimStart('.');
        var result = await picker.PickSaveFileAsync();
        return result?.Path;
    }

    public static async Task<string?> OpenFileAsync(Window owner, List<FileFilter> filters)
    {
        var picker = new FileOpenPicker(owner.AppWindow.Id)
        {
            SuggestedStartLocation = PickerLocationId.DocumentsLibrary,
            ViewMode = PickerViewMode.List,
        };
        foreach (var f in filters)
            foreach (var e in f.Extensions)
            {
                var ext = "." + e.TrimStart('.');
                if (!picker.FileTypeFilter.Contains(ext)) picker.FileTypeFilter.Add(ext);
            }
        if (picker.FileTypeFilter.Count == 0) picker.FileTypeFilter.Add("*");
        var result = await picker.PickSingleFileAsync();
        return result?.Path;
    }

    public static async Task<string?> PickFolderAsync(Window owner)
    {
        var picker = new FolderPicker(owner.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
        var result = await picker.PickSingleFolderAsync();
        return result?.Path;
    }

    /// <summary>"Patio.landscapelogics" → "Patio": the dialog adds the extension of the type the person picks.</summary>
    private static string StripExtension(string name, List<FileFilter> filters)
    {
        var lower = name.ToLowerInvariant();
        foreach (var ext in new[] { ".landscapelogics.json", ".groundwork.json" })
            if (lower.EndsWith(ext)) return name[..^ext.Length];
        foreach (var e in filters.SelectMany(f => f.Extensions))
        {
            var ext = "." + e.TrimStart('.').ToLowerInvariant();
            if (lower.EndsWith(ext)) return name[..^ext.Length];
        }
        return name;
    }
}
