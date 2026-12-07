using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace ClipShare.NativeWindow {
    internal static class Program {
        [STAThread]
        private static void Main(string[] args) {
            Uri url;
            if (args.Length != 1 || !Uri.TryCreate(args[0], UriKind.Absolute, out url) ||
                url.Host != "127.0.0.1" || url.Scheme != "http") return;
            var app = new Application();
            app.ShutdownMode = ShutdownMode.OnMainWindowClose;
            var window = new Window {
                Title = "Clipshare", Width = 1080, Height = 760,
                MinWidth = 610, MinHeight = 480,
                WindowStartupLocation = WindowStartupLocation.CenterScreen,
                Background = new SolidColorBrush(Color.FromRgb(8, 9, 15))
            };
            var web = new WebView2();
            window.Content = web;
            window.Loaded += async (sender, e) => {
                try {
                    var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                        "ClipShare", "WebView2");
                    Directory.CreateDirectory(data);
                    var environment = await CoreWebView2Environment.CreateAsync(null, data, null);
                    await web.EnsureCoreWebView2Async(environment);
                    web.CoreWebView2.Settings.AreDevToolsEnabled = false;
                    web.CoreWebView2.NewWindowRequested += (s, request) => {
                        request.Handled = true;
                        Uri external;
                        if (request.IsUserInitiated &&
                            Uri.TryCreate(request.Uri, UriKind.Absolute, out external) &&
                            (external.Scheme == "https" || external.Scheme == "http") &&
                            external.Host != "127.0.0.1") {
                            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(external.ToString()) {
                                UseShellExecute = true
                            });
                        }
                    };
                    web.Source = url;
                } catch (Exception error) {
                    window.Content = new TextBlock {
                        Text = "ClipShare could not open its window.\n" + error.Message,
                        Foreground = Brushes.White, Margin = new Thickness(24),
                        TextWrapping = TextWrapping.Wrap
                    };
                }
            };
            app.Run(window);
        }
    }
}
