using System;
using System.Windows;
using System.Windows.Threading;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OneFetch {
    static class Tests {
        static void Require(bool v,string text) { if(!v)throw new Exception(text); }
        static void Render(Panel panel,bool small,string path) {
            panel.LayoutPanel(small);
            var view=(FrameworkElement)panel.Content;
            view.Measure(new Size(panel.Width,panel.Height));
            view.Arrange(new Rect(0,0,panel.Width,panel.Height));
            view.UpdateLayout();
            var pixels=new RenderTargetBitmap((int)panel.Width*2,(int)panel.Height*2,192,192,PixelFormats.Pbgra32);
            pixels.Render(view);
            var png=new PngBitmapEncoder();
            png.Frames.Add(BitmapFrame.Create(pixels));
            using(var stream=File.Create(path+".png"))png.Save(stream);
        }
        static void ClickAndWait(Panel panel) {
            var frame=new DispatcherFrame();
            var timer=new DispatcherTimer { Interval=TimeSpan.FromMilliseconds(100) };
            var started=DateTime.UtcNow;
            bool fired=false;
            timer.Tick+=(sender,e)=>{
                if(!fired) {fired=true; panel.ClickDownload();return;}
                if(!panel.Working || (DateTime.UtcNow-started).TotalMinutes>5) {
                    timer.Stop();frame.Continue=false;
                }
            };
            timer.Start();
            Dispatcher.PushFrame(frame);
            Require(!panel.Working,"timeout");
            foreach(var p in panel.Items) {
                Require(p.FilePath!=null,p.Name+" "+p.Error);
                Require(p.Latest.Valid(p.FilePath),p.Name+" verification");
                Console.WriteLine("PASS "+Path.GetFileName(p.FilePath)+" "+new FileInfo(p.FilePath).Length+" bytes");
            }
        }
        [STAThread] public static int Main() {
            try {
                Require(Product.Newer("2.10.0","2.9.1"),"numeric order");
                Require(!Product.Newer("2.10.0","2.10.0.0"),"MSI version padding");
                Require(Schedule.Valid("10:00") && !Schedule.Valid("25:00"),"daily check");
                var app=new Application();
                var panel=new Panel();
                var items=panel.Items;
                Require(Package.NameFor(items[0],"1.0.0",true).EndsWith("_arm64-setup.exe"),"ARM64");
                Require(Package.NameFor(items[1],"4.0.0",false).EndsWith("-Windows.msi"),"AMD64");
                string temp=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString("N"));
                try {
                    panel.TestFolder=temp;
                    ClickAndWait(panel);
                    Require(Directory.GetFiles(temp).Length==3,"one click must save exactly three files");
                    var originals=items.Select(p=>File.GetLastWriteTimeUtc(p.FilePath)).ToArray();
                    panel.RecordCheck();
                    ClickAndWait(panel);
                    Require(Directory.GetFiles(temp).Length==3,"cache reuse");
                    Require(originals.SequenceEqual(items.Select(p=>File.GetLastWriteTimeUtc(p.FilePath))),"no rewrite");
                    Console.WriteLine("PASS actual WPF button, three files, second click reuses the same files");
                    foreach(var p in items)p.Installed=p.Latest.Version;
                    panel.RecordCheck();
                    Require(panel.Updates==0,"current");
                    Render(panel,false,"windows"); Render(panel,true,"windows-orb");
                    items[1].Installed="3.20.1";Require(panel.Updates==1,"badge value");
                    Render(panel,false,"windows-update"); Render(panel,true,"windows-badge");
                    Console.WriteLine("PASS Windows panel + badge + 3 official installers");
                } finally { if(Directory.Exists(temp))Directory.Delete(temp,true); }
                app.Shutdown();
                return 0;
            } catch(Exception e){Console.Error.WriteLine(e);return 1;}
        }
    }
}
