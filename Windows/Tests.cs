using System;
using System.Windows;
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
                    var token=new CancellationTokenSource(TimeSpan.FromMinutes(5)).Token;
                    Task.Run(async ()=> {
                        foreach(var p in items) {
                            Console.WriteLine("Checking "+p.Name);
                            var detected=p.LocalVersion();
                            Console.WriteLine(detected==null ? "No local copy":"Local copy detected");
                            p.Latest=await Package.Lookup(p,token);
                            Console.WriteLine("Official version "+p.Latest.Version);
                            p.Installed=p.Latest.Version;
                        }
                        await Task.WhenAll(items.Select(async p=>{
                            var a=await p.Latest.Download(p.Name,temp,s=>{},token);
                            Require(p.Latest.Valid(a),p.Name+" verification");
                            var b=await p.Latest.Download(p.Name,temp,s=>{},token);
                            Require(a==b,"cache hit");
                            Console.WriteLine("PASS "+Path.GetFileName(a)+" "+new FileInfo(a).Length+" bytes");
                        }));
                        Require(Directory.GetFiles(temp).Length==3,"three distinct downloads");
                    }).GetAwaiter().GetResult();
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
