using System;
using System.IO;
using System.Globalization;
using System.Security.Principal;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace OneFetch {
    internal sealed class Schedule {
        const string Key=@"Software\01Player\OneFetch";
        public string Time="10:00";
        public bool Enabled=true;
        public static readonly string UserId=WindowsIdentity.GetCurrent().User.Value;
        public static string TaskName => "01Player-OneFetch-" + UserId;
        public static string Folder {
            get {
                IntPtr path;
                Guid downloads=new Guid("374DE290-123F-4565-9164-39C4925E467B");
                if(SHGetKnownFolderPath(ref downloads,0,IntPtr.Zero,out path)!=0)
                    return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Downloads","零一一键下载");
                try { return Path.Combine(Marshal.PtrToStringUni(path),"零一一键下载"); }
                finally { Marshal.FreeCoTaskMem(path); }
            }
        }
        [DllImport("shell32.dll")] static extern int SHGetKnownFolderPath(ref Guid id,uint flags,IntPtr token,out IntPtr path);

        public static bool Valid(string time) {
            DateTime value;
            return DateTime.TryParseExact(time,"HH:mm",CultureInfo.InvariantCulture,DateTimeStyles.None,out value);
        }
        public Schedule() {
            using(var key=Registry.CurrentUser.OpenSubKey(Key)) {
                if(key==null)return;
                var text=key.GetValue("Time") as string;
                if(Valid(text))Time=text;
                Enabled=(int)key.GetValue("Enabled",1)==1;
            }
        }
        public void Register(string time,bool enabled) {
            if(!Valid(time))throw new ArgumentException("请使用 24 小时制，例如 10:00");
            dynamic service=Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service"));
            service.Connect();
            dynamic folder=service.GetFolder(@"\");
            string path=Process.GetCurrentProcess().MainModule.FileName;
            dynamic old=null;
            try { old=folder.GetTask(TaskName); } catch(FileNotFoundException) { }
            catch(COMException ex) when ((uint)ex.ErrorCode==0x80070002) { }
            if(old!=null && old.Definition.RegistrationInfo.Description!="零一一键下载 · 每日版本检查")
                throw new IOException("定时任务名被占用");
            if(enabled) {
                dynamic task=service.NewTask(0);
                task.RegistrationInfo.Description="零一一键下载 · 每日版本检查";
                task.Principal.UserId=UserId;
                task.Principal.LogonType=3;
                task.Principal.RunLevel=0;
                task.Settings.StartWhenAvailable=true;
                task.Settings.DisallowStartIfOnBatteries=false;
                task.Settings.StopIfGoingOnBatteries=false;
                task.Settings.ExecutionTimeLimit="PT0S";
                task.Settings.MultipleInstances=0;
                dynamic trigger=task.Triggers.Create(2);
                trigger.StartBoundary=DateTime.Now.ToString("yyyy-MM-dd",CultureInfo.InvariantCulture)+"T"+time+":00";
                trigger.DaysInterval=1;
                dynamic action=task.Actions.Create(0);
                action.Path=path;
                action.Arguments="--scheduled";
                folder.RegisterTaskDefinition(TaskName,task,6,UserId,null,3,null);
            } else if(old!=null) folder.DeleteTask(TaskName,0);
            using(var k=Registry.CurrentUser.CreateSubKey(Key)) {
                k.SetValue("Enabled",enabled?1:0);
                k.SetValue("Time",time);
            }
            Enabled=enabled;
            Time=time;
        }
    }
}
