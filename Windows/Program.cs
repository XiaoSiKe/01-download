using System;
using System.IO;
using System.Linq;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using System.Reflection;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Threading;
using System.Windows.Automation;
using Microsoft.Win32;
using Forms=System.Windows.Forms;
using Drawing=System.Drawing;

[assembly: AssemblyTitle("零一一键下载")]
[assembly: AssemblyProduct("零一一键下载")]
[assembly: AssemblyVersion("2.0.0.0")]
[assembly: AssemblyFileVersion("2.0.0.0")]

namespace OneFetch {
    class Program {
        [STAThread]
        public static int Main(string[] args) {
            bool scheduled=args.Contains("--scheduled");
            bool first;
            string scope=@"Local\OneFetch-"+Schedule.UserId;
            using(var mutex=new Mutex(true,scope,out first))
            using(var daily=new EventWaitHandle(false,EventResetMode.AutoReset,scope+"-time"))
            using(var launch=new EventWaitHandle(false,EventResetMode.AutoReset,scope+"-open")) {
                if(!first) { (scheduled?daily:launch).Set(); return 0; }
                var app=new Application();
                var panel=new Panel();
                app.MainWindow=panel;
                var check=ThreadPool.RegisterWaitForSingleObject(daily,(s,b)=>app.Dispatcher.InvokeAsync(()=>panel.Check(true)),null,-1,false);
                var open=ThreadPool.RegisterWaitForSingleObject(launch,(s,b)=>app.Dispatcher.InvokeAsync(()=>panel.ShowPanel(false)),null,-1,false);
                app.Startup+=(s,e)=>panel.Start(scheduled);
                app.Run();
                check.Unregister(null);
                open.Unregister(null);
                mutex.ReleaseMutex();
            }
            return 0;
        }
    }

    internal sealed class Panel : Window {
        internal readonly Product[] Items=Product.All();
        readonly Schedule schedule=new Schedule();
        readonly Forms.NotifyIcon tray=new Forms.NotifyIcon();
        readonly Brush white=Brushes.White, muted=Gray(178);
        readonly BitmapImage mark=new BitmapImage();
        const string NameText="零一一键下载";
        const string PositionKey=@"Software\01Player\OneFetch";
        bool compact=true, busy, critical, hasChecked, isUpdating, quitting, scheduledOnly, checkPending;
        double right, top;
        readonly DispatcherTimer backupTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(20) };
        DateTime last;
        string result, scheduleWarning;
        Point down;
        bool moved;
        CancellationTokenSource cancel;
        TextBlock title, caption, ring;
        TextBlock[] versions=new TextBlock[3], states=new TextBlock[3];
        Button primary,secondary,clock;
        internal int Updates => Items.Count(p=>p.Update);
        int Ready => Items.Count(p=>p.Eligible);
        static SolidColorBrush Gray(byte value) => new SolidColorBrush(Color.FromRgb(value,value,value));
        static Border Card(byte tone,int radius,byte line) => new Border { Background=Gray(tone),
            BorderBrush=Gray(line),BorderThickness=new Thickness(1),CornerRadius=new CornerRadius(radius) };
        static TextBlock Label(string text,double size, Brush foreground, bool strong=false) =>
            new TextBlock {Text=text,Foreground=foreground,FontSize=size,FontWeight=strong?FontWeights.SemiBold:FontWeights.Normal,
                TextTrimming=TextTrimming.CharacterEllipsis,VerticalAlignment=VerticalAlignment.Center};
        static void Place(Canvas parent,FrameworkElement v,double x,double y,double w,double h) {
            if(v is TextBlock) v=new Border { Child=v };
            v.Width=w; v.Height=h; Canvas.SetLeft(v,x);Canvas.SetTop(v,y);parent.Children.Add(v);
        }
        static System.Windows.Shapes.Path LineIcon(string path, double size) {
            return new System.Windows.Shapes.Path { Data=Geometry.Parse(path), Stroke=Brushes.White,
                Width=size,Height=size,StrokeThickness=1.3,Stretch=Stretch.Uniform,
                StrokeStartLineCap=PenLineCap.Round,StrokeEndLineCap=PenLineCap.Round,
                StrokeLineJoin=PenLineJoin.Round,VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Center };
        }
        Image Logo()=>new Image {Source=mark,Stretch=Stretch.Uniform};
        Button Key(string text,string help,Action action,bool main=false,bool flat=false) {
            var b=new Button {Content=text,FontSize=13,FontWeight=FontWeights.SemiBold,ToolTip=help,Cursor=Cursors.Hand,
                Foreground=main?Brushes.Black:white,Background=main?Gray(246):flat?Brushes.Transparent:Gray(35),
                BorderBrush=main||flat?Brushes.Transparent:Gray(57),BorderThickness=new Thickness(1)};
            var box=new FrameworkElementFactory(typeof(Border));
            box.SetValue(Border.CornerRadiusProperty,new CornerRadius(flat?7:10));
            box.SetValue(Border.BackgroundProperty,new TemplateBindingExtension(Button.BackgroundProperty));
            box.SetValue(Border.BorderBrushProperty,new TemplateBindingExtension(Button.BorderBrushProperty));
            box.SetValue(Border.BorderThicknessProperty,new TemplateBindingExtension(Button.BorderThicknessProperty));
            var content=new FrameworkElementFactory(typeof(ContentPresenter));
            content.SetValue(HorizontalAlignmentProperty,HorizontalAlignment.Center);
            content.SetValue(VerticalAlignmentProperty,VerticalAlignment.Center);
            box.AppendChild(content);
            b.Template=new ControlTemplate(typeof(Button)){VisualTree=box};
            var normal=b.Background;
            b.MouseEnter+=(s,e)=>b.Background=main?Gray(221):Gray(49);
            b.MouseLeave+=(s,e)=>b.Background=normal;
            b.Click+=(s,e)=>action();
            AutomationProperties.SetName(b,help);
            return b;
        }
        public Panel() {
            Title=NameText;
            FontFamily=new FontFamily("Segoe UI, Microsoft YaHei UI");
            WindowStyle=WindowStyle.None; AllowsTransparency=true; Background=Brushes.Transparent;
            ResizeMode=ResizeMode.NoResize; Topmost=true; ShowInTaskbar=false; ShowActivated=false;
            UseLayoutRounding=true;
            using(var s=Assembly.GetExecutingAssembly().GetManifestResourceStream("Mark.png")) {
                mark.BeginInit();mark.CacheOption=BitmapCacheOption.OnLoad;mark.StreamSource=s;mark.EndInit();mark.Freeze();
            }
            var area=SystemParameters.WorkArea;
            right=area.Right-28; top=area.Top+96;
            using(var k=Registry.CurrentUser.OpenSubKey(PositionKey)) {
                if(k!=null) { right=(int)k.GetValue("Right",(int)right); top=(int)k.GetValue("Top",(int)top); }
            }
            PreviewKeyDown+=(s,e)=> {
                if(e.Key==System.Windows.Input.Key.Escape)ShowPanel(true);
                if(e.Key==System.Windows.Input.Key.R && Keyboard.Modifiers==ModifierKeys.Control)Check(false);
            };
            Closing+=(s,e)=> { if(!quitting && (busy||critical)) {e.Cancel=true;ShowPanel(true);} };
            Closed+=(s,e)=> { tray.Visible=false;tray.Dispose(); };
        }
        public void Start(bool scheduled) {
            if(!Environment.Is64BitOperatingSystem) {MessageBox.Show("需要 64 位 Windows 10 或 11"); Application.Current.Shutdown();return;}
            if(scheduled && !schedule.Enabled) {Application.Current.Shutdown();return;}
            tray.Icon=Drawing.Icon.ExtractAssociatedIcon(Process.GetCurrentProcess().MainModule.FileName);
            tray.Text=NameText;tray.Visible=true;
            tray.MouseClick+=(s,e)=>Dispatcher.InvokeAsync(()=>{ if(e.Button==Forms.MouseButtons.Left)ShowPanel(!compact);else ShowMenu(); });
            SystemEvents.DisplaySettingsChanged+=(s,e)=>Dispatcher.InvokeAsync(Position);
            scheduledOnly=scheduled;
            if(!scheduled) {
                ShowPanel(true);
                try { schedule.Register(schedule.Time,schedule.Enabled); }
                catch { scheduleWarning="系统未登记定时任务，点击时间重试"; }
            }
            backupTimer.Tick+=BackupTick;
            backupTimer.Start();
            Check(scheduled);
        }
        void BackupTick(object sender,EventArgs args) {
            var now=DateTime.Now;
            if(schedule.Enabled && scheduleWarning!=null && (now-last).TotalMinutes>1 &&
               now.ToString("HH:mm",System.Globalization.CultureInfo.InvariantCulture)==schedule.Time)Check(true);
        }
        void Position() {
            var area=SystemParameters.WorkArea;
            Left=Math.Max(area.Left+4,Math.Min(area.Right-Width-4,right-Width));
            Top=Math.Max(area.Top+4,Math.Min(area.Bottom-Height-4,top));
        }
        void Remember() {
            right=Left+Width;top=Top; Position();
            using(var key=Registry.CurrentUser.CreateSubKey(PositionKey)) {
                key.SetValue("Right",(int)right); key.SetValue("Top",(int)top);
            }
        }
        void Drag(UIElement area,bool orb) {
            area.MouseLeftButtonDown+=(s,e)=>{down=PointToScreen(e.GetPosition(this));moved=false;area.CaptureMouse();};
            area.MouseMove+=(s,e)=>{
                if(!area.IsMouseCaptured||e.LeftButton!=MouseButtonState.Pressed)return;
                Point current=PointToScreen(e.GetPosition(this));
                if(!moved && (current-down).Length<4)return;
                var delta=PresentationSource.FromVisual(this).CompositionTarget.TransformFromDevice.Transform(current-down);
                moved=true; Left+=delta.X;Top+=delta.Y;down=current;
            };
            area.MouseLeftButtonUp+=(s,e)=>{
                if(!area.IsMouseCaptured)return;
                area.ReleaseMouseCapture();
                if(moved)Remember(); else if(orb)ShowPanel(false);
            };
            area.MouseRightButtonUp+=(s,e)=>ShowMenu();
        }
        void ShowMenu() {
            var menu=new ContextMenu {Placement=PlacementMode.MousePoint,Background=Gray(28),Foreground=white};
            Action<string,Action> add=(text,action)=>{var entry=new MenuItem {Header=text};entry.Click+=(s,e)=>action();menu.Items.Add(entry);};
            add(compact?"展开面板":"收起为悬浮图标",()=>ShowPanel(!compact));
            add("检查更新",()=>Check(false));add("打开下载目录",Files);
            add("重置位置",()=>{right=SystemParameters.WorkArea.Right-28;top=SystemParameters.WorkArea.Top+96;Position();Remember();});
            add("退出",Quit);menu.IsOpen=true;
        }
        void Quit() {
            if(critical || busy) { ShowPanel(false);return; }
            quitting=true;Close();
        }
        void Files() {
            try {Directory.CreateDirectory(Schedule.Folder); Shell.Open(Schedule.Folder);}
            catch {MessageBox.Show("无法打开下载目录，请检查权限。",NameText);}
        }
        internal void LayoutPanel(bool small) {
            compact=small;
            Width=small?54:400;Height=small?54:394;
            if(small) {
                var root=new Canvas {Background=Brushes.Transparent,Cursor=Cursors.Hand};
                var tile=Card(16,15,80);tile.Child=Logo();tile.Padding=new Thickness(8);Place(root,tile,1,3,50,50);
                if(Updates>0||busy) {
                    var count=Card(255,10,14);
                    var t=Label(Updates>0?Updates.ToString():"…",11,Brushes.Black,true);
                    t.TextAlignment=TextAlignment.Center;count.Child=t;
                    Place(root,count,34,0,20,20);
                }
                Drag(root,true);Content=root;
                root.ToolTip=NameText+" · "+(Updates>0?Updates+" 款可更新":"单击展开，拖动移位");
            } else {
                var box=Card(17,22,62);
                box.Background=new LinearGradientBrush(Gray(27).Color,Gray(13).Color,55);
                var canvas=new Canvas();box.Child=canvas;Content=box;
                var strip=new Canvas {Background=Brushes.Transparent,Cursor=Cursors.SizeAll};
                Place(canvas,strip,0,0,244,46);Drag(strip,false);
                Place(strip,Logo(),20,18,22,22);Place(strip,Label(NameText,14.5,white,true),49,12,174,32);
                Place(canvas,Key("↻","检查更新",()=>Check(false),false,true),254,14,28,28);
                var folder=Key("","打开下载目录",Files,false,true);
                folder.Content=LineIcon("M1,4 Q1,3 2,3 H6 L8,5 H16 Q17,5 17,6 V14 Q17,15 16,15 H2 Q1,15 1,14 Z M1,7 H17",15);
                Place(canvas,folder,286,14,28,28);
                Place(canvas,Key("—","收起为悬浮图标",()=>ShowPanel(true),false,true),323,14,27,28);
                Place(canvas,Key("✕","退出",Quit,false,true),354,14,27,28);
                title=Label("",24,white,true);caption=Label("",12,muted);
                Place(canvas,title,21,53,292,39);Place(canvas,caption,22,94,300,24);
                var circle=Card(19,23,221);circle.BorderThickness=new Thickness(2);
                ring=Label("",19,white,true);ring.TextAlignment=TextAlignment.Center;circle.Child=ring;
                Place(canvas,circle,329,65,44,44);
                Place(canvas,Card(28,14,46),18,131,362,151);
                for(int i=0;i<3;i++) {
                    var p=Items[i];int y=132+i*50;
                    if(i>0)Place(canvas,new Border{Background=Gray(51)},32,y,334,1);
                    var glyph=Card(37,8,64);
                    glyph.Child=LineIcon(new[]{
                      "M10 1 A9 9 0 1 0 10 19 A9 9 0 1 0 10 1 M10 1 C3 6 3 14 10 19 C17 14 17 6 10 1 M1 10 H19",
                      "M3 6 H18 L14 2 M17 14 H2 L6 18",
                      "M5 2 H15 Q19 2 19 6 V11 Q19 15 15 15 H9 L4 19 V15 Q1 15 1 11 V6 Q1 2 5 2 Z M6 7 H14 M6 10 H11"
                    }[i],16);
                    Place(canvas,glyph,32,y+11,28,28);
                    Place(canvas,Label(p.Name,14,white,true),70,y,105,49);
                    versions[i]=Label("",12,muted);versions[i].FontFamily=new FontFamily("Consolas");
                    versions[i].TextAlignment=TextAlignment.Right;
                    Place(canvas,versions[i],170,y,164,49);
                    states[i]=Label("",14,white);Place(canvas,states[i],348,y,23,49);
                    var target=new Border{Background=Brushes.Transparent, Cursor=Cursors.Hand,ToolTip="点击查看 "+p.Name+" 的下载与更新选项"};
                    target.MouseLeftButtonUp+=(s,e)=>ItemMenu(p);target.MouseRightButtonUp+=(s,e)=>ItemMenu(p);
                    target.MouseEnter+=(s,e)=>target.Background=new SolidColorBrush(Color.FromArgb(14,255,255,255));
                    target.MouseLeave+=(s,e)=>target.Background=Brushes.Transparent;
                    Place(canvas,target,22,y+3,354,43);
                }
                Place(canvas,Label("◷  定时检查",12.5,muted),22,286,135,40);
                clock=Key("","设置检查时间",TimeDialog,false,true);
                Place(canvas,clock,217,290,123,32);
                var track=Card(schedule.Enabled?(byte)246:(byte)76,10,42);
                var thumb=Card(schedule.Enabled?(byte)8:(byte)240,8,35);
                thumb.Width=14;thumb.Height=14;thumb.Margin=new Thickness(2,0,2,0);
                thumb.HorizontalAlignment=schedule.Enabled?HorizontalAlignment.Right:HorizontalAlignment.Left;
                track.Child=thumb;track.Cursor=Cursors.Hand;track.ToolTip="每天检查更新";
                track.MouseLeftButtonUp+=(s,e)=>SaveTime(schedule.Time,!schedule.Enabled);
                Place(canvas,track,346,296,32,20);
                bool update=Ready>0;
                primary=Key("↓  一键下载 3 款","保存三个官方安装包",()=>Run(Items,false),!update);
                secondary=Key("","检查或更新",()=>{if(busy){if(!critical)cancel?.Cancel();}else if(Ready==0)Check(false);else Run(Items.Where(x=>x.Eligible).ToArray(),true);},update);
                Place(canvas,primary,18,333,176,41);Place(canvas,secondary,204,333,176,41);
            }
            Paint();
        }
        public void ShowPanel(bool small) {
            scheduledOnly=false;
            LayoutPanel(small);Position(); Show();
            if(!small && !busy && last<DateTime.Now.AddMinutes(-5))Check(false);
        }
        void ItemMenu(Product p) {
            var menu=new ContextMenu{Placement=PlacementMode.MousePoint};
            var info=new MenuItem{Header=p.Error??(p.Name+"   "+(p.Latest?.Version??"")),IsEnabled=false};menu.Items.Add(info);
            Action<string,Action> add=(text,act)=>{var m=new MenuItem{Header=text};m.Click+=(s,e)=>act();menu.Items.Add(m);};
            if(!busy) {
                add("下载安装包",()=>Run(new[]{p},false));
                if(p.Eligible)add(p.Update?"更新此应用":"安装此应用",()=>Run(new[]{p},true));
            }
            add("打开官方发布页",()=>Shell.Open(p.Home));menu.IsOpen=true;
        }
        void TimeDialog() {
            var d=new Window{Owner=this,WindowStyle=WindowStyle.ToolWindow,Title="定时检查",Width=270,Height=145,
                WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=Gray(20),ResizeMode=ResizeMode.NoResize,Topmost=true};
            var c=new Canvas();d.Content=c;
            Place(c,Label("每天，24 小时制",13,muted),18,14,125,30);
            var input=new TextBox {Text=schedule.Time,FontSize=14,Background=Gray(34),Foreground=white,
                VerticalContentAlignment=VerticalAlignment.Center,HorizontalContentAlignment=HorizontalAlignment.Center,MaxLength=5};
            Place(c,input,148,14,90,30);
            Place(c,Key("取消","取消",()=>d.Close()),18,57,103,32);
            Place(c,Key("保存","保存",()=>{if(!Schedule.Valid(input.Text)){input.SelectAll();input.Focus();return;}d.Close();SaveTime(input.Text,true);},true),135,57,103,32);
            d.ShowDialog();
        }
        void SaveTime(string when,bool enabled) {
            try { schedule.Register(when,enabled);scheduleWarning=null; }
            catch { scheduleWarning="未能保存，请检查 Windows 任务计划程序"; }
            LayoutPanel(false);
        }
        #if VERIFY
        internal string TestFolder;
        internal bool Working => busy;
        internal void RecordCheck() { last=DateTime.Now;hasChecked=true;result=null;foreach (var p in Items)p.State=null; }
        internal void ClickDownload() {
            LayoutPanel(false);
            if(!primary.IsEnabled)throw new Exception("download button disabled");
            primary.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        }
        #endif
        void Paint() {
            tray.Text=NameText+(Updates>0?" · "+Updates+" 款可更新":"");
            if(compact)return;
            int failed=Items.Count(x=>x.Error!=null);
            title.Text=busy?(critical?"正在安装":cancel==null?"正在检查更新":isUpdating?"正在准备更新":"正在下载"):
                result??(Updates>0?Updates+" 款应用可更新":failed>0?failed+" 款需要检查":Ready>0?Ready+" 款应用可安装":"全部已是最新");
            caption.Text=scheduleWarning??(failed>0?"点击对应行查看原因":Ready>0?"安装可能需要系统确认，请先保存工作":
                hasChecked?"3 款应用  ·  "+last.ToString("HH:mm")+" 已检查":"正在获取官方正式版信息");
            ring.Text=busy?"…":failed>0?"!":Ready>0?"↑":"✓";
            clock.Content=schedule.Enabled?"每天 "+schedule.Time+"  ⌄":"已关闭";
            for(int i=0;i<3;i++) {
                var p=Items[i];
                versions[i].Text=p.State??(p.Error!=null?"查看原因":p.Latest==null?"检查中":p.Update?"→ "+p.Latest.Version:p.Installed??p.Latest.Version);
                states[i].Text=p.Error!=null?"!":p.Eligible?"↑":p.State!=null&&busy?"…":"✓";
            }
            primary.IsEnabled=!busy; primary.Opacity=busy?0.48:1;
            secondary.IsEnabled=!critical && (!busy || cancel!=null);
            secondary.Content=busy?(critical?"安装中":cancel==null?"检查中":"停止"):
                Ready==0?"↻  检查更新":(Updates==Ready?"一键更新 ":Updates==0?"一键安装 ":"安装与更新 ")+Ready+" 款";
        }
        public async void Check(bool scheduled) {
            if(scheduled && !schedule.Enabled)return;
            if(busy){if(scheduled)checkPending=true;return;}
            busy=true;result=null;Paint();
            using(var timeout=new CancellationTokenSource(TimeSpan.FromSeconds(55))) {
                await Task.WhenAll(Items.Select(p=>Query(p,timeout.Token)));
            }
            last=DateTime.Now;hasChecked=true;busy=false;
            if(scheduledOnly && Updates==0) {quitting=true;Application.Current.Shutdown();return;}
            if(scheduledOnly)ShowPanel(true);else LayoutPanel(compact);
            checkPending=false;
        }
        async Task Query(Product p,CancellationToken token) {
            p.Error=null;p.State=null;p.Latest=null;p.LocalIssue=null;
            try {
                p.Latest=await Package.Lookup(p,token);
                try { p.Installed=await Task.Run(()=>p.LocalVersion()); }
                catch { p.LocalIssue="无法读取本机版本，可下载后手动安装";p.Error=p.LocalIssue; }
            } catch(Exception e){p.Error=e.Message;}
        }
        async Task Fetch(Product p,CancellationToken token) {
            try {
                if(p.Latest==null || last<DateTime.Now.AddMinutes(-5))await Query(p,token);
                if(p.Latest==null)return;
                p.Error=null;p.State="准备中";Paint();
                if(isUpdating && !p.Eligible){p.State=null;p.Error=p.LocalIssue;return;}
                var source=cancel;
                #if VERIFY
                var folder=TestFolder;
                #else
                var folder=Schedule.Folder;
                #endif
                p.FilePath=await Task.Run(()=>p.Latest.Download(p.Name,folder,value=>Dispatcher.InvokeAsync(()=>{
                    if(cancel==source && p.FilePath==null){p.State=value;Paint();}
                }),token),token);
                p.State="已下载";
            } catch(Exception e){p.Error=token.IsCancellationRequested?"下载已停止":e.Message;p.State=null;}
            Paint();
        }
        async void Run(Product[] items,bool install) {
            if(busy)return;
            busy=true;isUpdating=install;cancel=new CancellationTokenSource(TimeSpan.FromMinutes(45));
            foreach(var p in items) {p.FilePath=null;p.State=null;}
            LayoutPanel(compact);
            try {
                await Task.WhenAll(items.Select(p=>Fetch(p,cancel.Token)));
                if(install)foreach(var p in items.OrderBy(p=>p.Id==0?1:0)) {
                    if(cancel.IsCancellationRequested || p.FilePath==null)continue;
                    critical=true;p.State="安装中";Paint();
                    try {await Task.Run(()=>Shell.Upgrade(p));p.Installed=await Task.Run(()=>p.LocalVersion());p.State="已完成";}
                    catch(Exception e){p.Error=e.Message;p.State=null;}
                    finally {critical=false;}
                }
                result=cancel.IsCancellationRequested?"已停止":items.Any(p=>p.Error!=null)?"部分项目未完成":
                    install?"安装与更新已完成":"已备好 "+items.Length+" 个安装包";
                #if !VERIFY
                if(!install && !cancel.IsCancellationRequested && items.Any(p=>p.FilePath!=null))Files();
                #endif
            } finally {
                cancel.Dispose();cancel=null;busy=false;isUpdating=false;
                LayoutPanel(compact);
                if(checkPending)Check(true);
            }
        }
    }
}
