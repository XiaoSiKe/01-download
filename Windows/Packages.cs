using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using Microsoft.Win32;

namespace OneFetch {
    internal sealed class Product {
        public readonly string Name, Repo;
        public readonly int Id;
        public Product(int id, string name, string repo = null) { Id = id; Name = name; Repo = repo; }
        public static Product[] All() => new[] {
            new Product(0, "Clash Verge", "clash-verge-rev/clash-verge-rev"),
            new Product(1, "CC Switch", "farion1231/cc-switch"),
            new Product(2, "ChatGPT")
        };
        public string Home => Repo == null ? "https://chatgpt.com/download/" : "https://github.com/" + Repo + "/releases/latest";
        public string Installed, Error, State, FilePath, LocalIssue;
        public Package Latest;
        public bool Update => LocalIssue == null && Installed != null && Latest != null && Newer(Latest.Version, Installed);
        public bool Eligible => LocalIssue == null && Latest != null && (Installed == null || Update);
        public static bool Newer(string next, string old) {
            Version a, b;
            if (!Version.TryParse(next, out a) || !Version.TryParse(old, out b)) return false;
            Func<Version,Version> padded = v => new Version(v.Major, v.Minor, Math.Max(0,v.Build), Math.Max(0,v.Revision));
            return padded(a) > padded(b);
        }
        public string LocalVersion() {
            if (Id == 2) {
                var value = Shell.ReadPS("(Get-AppxPackage -Name OpenAI.Codex | Select-Object -First 1).Version");
                return Package.IsVersion(value) ? value : null;
            }
            var names = Id == 0 ? new[]{"Clash Verge", "Clash Verge Rev", "Clash Verge Rev Service Client"} : new[]{"CC Switch","CC-Switch"};
            var found = new List<string>();
            foreach (var hive in new[]{RegistryHive.CurrentUser, RegistryHive.LocalMachine})
            foreach (var view in new[]{RegistryView.Registry64, RegistryView.Registry32}) {
                using (var root = RegistryKey.OpenBaseKey(hive, view))
                using (var uninstall = root.OpenSubKey(@"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall")) {
                    if (uninstall == null) continue;
                    foreach (var key in uninstall.GetSubKeyNames()) {
                        try {
                            using (var row = uninstall.OpenSubKey(key)) {
                                if (row == null) continue;
                                string label = (row.GetValue("DisplayName") as string ?? "").Trim();
                                string version = (row.GetValue("DisplayVersion") as string ?? "").Trim().TrimStart('v');
                                if (names.Contains(label, StringComparer.OrdinalIgnoreCase) && Package.IsVersion(version))
                                    found.Add(version);
                            }
                        } catch (UnauthorizedAccessException) { }
                    }
                }
            }
            return found.OrderByDescending(v => new Version(v)).FirstOrDefault();
        }
    }

    internal sealed class Package {
        public string Version, Url, Sha, Extension;
        public long Size;
        public const string StoreId = "9PLM9XGG6VKS";
        internal const string StoreUrl = "https://get.microsoft.com/installer/download/" + StoreId;
        const string OpenAI = "https://persistent.oaistatic.com/codex-app-prod/windows-store-update.json";
        public static bool IsArm => String.Equals(Environment.GetEnvironmentVariable("PROCESSOR_ARCHITEW6432") ??
            Environment.GetEnvironmentVariable("PROCESSOR_ARCHITECTURE"), "ARM64", StringComparison.OrdinalIgnoreCase);
        public static bool IsVersion(string text) {
            System.Version v;
            return text != null && Regex.IsMatch(text, @"^[0-9]{1,9}(\.[0-9]{1,9}){1,3}\z") && System.Version.TryParse(text, out v);
        }
        static readonly HttpClient client = Client();
        static HttpClient Client() {
            ServicePointManager.SecurityProtocol = SecurityProtocolType.SystemDefault;
            var c = new HttpClient(new HttpClientHandler { AllowAutoRedirect=false, UseCookies=false,
                AutomaticDecompression=DecompressionMethods.GZip | DecompressionMethods.Deflate });
            c.Timeout = TimeSpan.FromSeconds(45);
            c.DefaultRequestHeaders.UserAgent.ParseAdd("ZeroOneDownload-Windows/2.0");
            return c;
        }

        static bool Redirect(Uri u, bool github) {
            return github && u.IsAbsoluteUri && u.Scheme=="https" && u.IsDefaultPort && u.UserInfo.Length==0 &&
                new[]{"github.com","release-assets.githubusercontent.com","objects.githubusercontent.com"}.Contains(u.Host);
        }
        static async Task<HttpResponseMessage> Get(string url, CancellationToken token) {
            var uri = new Uri(url);
            var github = uri.Host == "github.com";
            for (int i=0; i<5; i++) {
                var r = await client.GetAsync(uri,HttpCompletionOption.ResponseHeadersRead,token).ConfigureAwait(false);
                if (r.StatusCode == HttpStatusCode.OK) return r;
                var status=(int)r.StatusCode;
                var loc = r.Headers.Location;
                r.Dispose();
                if (status>=300 && status<400 && loc != null) {
                    uri = new Uri(uri,loc);
                    if (Redirect(uri,github)) continue;
                }
                throw new IOException("官方服务器 HTTP " + status);
            }
            throw new IOException("服务器跳转次数过多");
        }
        static async Task<string> ReadText(string url, CancellationToken token) {
            using (var r = await Get(url,token).ConfigureAwait(false)) {
                await r.Content.LoadIntoBufferAsync(4000000).ConfigureAwait(false);
                return await r.Content.ReadAsStringAsync().ConfigureAwait(false);
            }
        }
        internal static string NameFor(Product p, string version, bool arm) {
            return p.Id == 0 ? "Clash.Verge_" + version + (arm ? "_arm64" : "_x64") + "-setup.exe" :
                "CC-Switch-v" + version + "-Windows" + (arm ? "-arm64" : "") + ".msi";
        }
        static Package FromAsset(Product p, string version, string url, string digest, long size) {
            if (!IsVersion(version) || digest == null || !Regex.IsMatch(digest, @"^sha256:[a-f0-9]{64}\z") ||
                size < 0 || size > 1000000000L) throw new IOException("安装包校验信息异常");
            var expected = "https://github.com/" + p.Repo + "/releases/download/v" + version + "/" + NameFor(p,version,IsArm);
            if (url != expected) throw new IOException("来源与正式版本不符");
            return new Package { Version=version, Url=url, Sha=digest.Substring(7), Size=size, Extension=Path.GetExtension(url) };
        }
        public static Package Parse(Product p, string json) {
            var info = new JavaScriptSerializer { MaxJsonLength=4000000 }.Deserialize<Dictionary<string,object>>(json);
            if (p.Id == 2) {
                var build=(string)info["buildVersion"];
                if (!IsVersion(build) || (string)info["storeProductId"]!=StoreId || (string)info["packageIdentity"]!="OpenAI.Codex")
                    throw new IOException("ChatGPT 官方版本或商店标识有变");
                return new Package { Version=build, Url=StoreUrl, Extension=".exe" };
            }
            var tag=(string)info["tag_name"];
            if ((bool)info["prerelease"] || (bool)info["draft"] || !tag.StartsWith("v") || !IsVersion(tag.Substring(1)))
                throw new IOException("正式版本格式不符");
            var v=tag.Substring(1);
            foreach (Dictionary<string,object> a in (System.Collections.IEnumerable)info["assets"]) {
                if ((string)a["name"]==NameFor(p,v,IsArm))
                    return FromAsset(p,v,(string)a["browser_download_url"],(string)a["digest"],Convert.ToInt64(a["size"]));
            }
            throw new IOException("没有找到适配本机的正式版");
        }
        public static async Task<Package> Lookup(Product p, CancellationToken token) {
            if (p.Id == 2) return Parse(p,await ReadText(OpenAI,token).ConfigureAwait(false));
            try {
                string json=await ReadText("https://api.github.com/repos/"+p.Repo+"/releases/latest",token).ConfigureAwait(false);
                return Parse(p,json);
            } catch (IOException) {
                // 共享网络的 GitHub API 配额可能已用完，回退到同一仓库的正式发布页。
                string tag;
                using(var page=await Get(p.Home,token).ConfigureAwait(false)) {
                    var link=page.RequestMessage.RequestUri;
                    tag=link.Segments.Last();
                    if(!tag.StartsWith("v") || !IsVersion(tag.Substring(1)) ||
                       link.AbsoluteUri!="https://github.com/"+p.Repo+"/releases/tag/"+tag) throw;
                }
                string v=tag.Substring(1);
                var html=await ReadText("https://github.com/"+p.Repo+"/releases/expanded_assets/"+tag,token).ConfigureAwait(false);
                string path="/"+p.Repo+"/releases/download/"+tag+"/"+NameFor(p,v,IsArm);
                int start=html.IndexOf("href=\""+path+"\"",StringComparison.Ordinal);
                if(start<0) throw;
                int end=html.IndexOf("href=\"/", start+6,StringComparison.Ordinal);
                string item=html.Substring(start,Math.Min(6000,(end<0?html.Length:end)-start));
                string sha=Regex.Match(item,"sha256:[a-f0-9]{64}").Value;
                return FromAsset(p,v,"https://github.com"+path,sha,0);
            }
        }

        internal bool Valid(string file) {
            var fi = new FileInfo(file);
            if (!fi.Exists || (fi.Attributes & FileAttributes.ReparsePoint)!=0 || fi.Length<100000 ||
                fi.Length>1000000000 || (Size>0 && fi.Length!=Size)) return false;
            if (Sha != null) {
                using(var h=SHA256.Create())
                using(var s=File.OpenRead(file))
                    return BitConverter.ToString(h.ComputeHash(s)).Replace("-","").ToLowerInvariant()==Sha;
            }
            if (Url!=StoreUrl || fi.Length>32000000) return false;
            var data=File.ReadAllBytes(file);
            bool product=Encoding.Unicode.GetString(data).Contains(StoreId) || Encoding.ASCII.GetString(data).Contains(StoreId);
            return product && Shell.ReadPS("$s=Get-AuthenticodeSignature -LiteralPath $env:ONEFETCH_PACKAGE; if ($s.Status -eq 'Valid' -and $s.SignerCertificate.Subject -match '(^|, )CN=Microsoft Corporation(,|$)') { 'valid' } else { Write-Error $s.Status; exit 1 }",file)=="valid";
        }
        [System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode, SetLastError=true)]
        static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFile(string path,uint access,uint share,
            IntPtr security,uint disposition,uint attributes,IntPtr template);

        static void MarkInternetFile(string path) {
            // .NET Framework 的普通路径校验不支持 NTFS 命名流，直接写入系统来源标记。
            using (var handle=CreateFile(path+":Zone.Identifier",0x40000000,1,IntPtr.Zero,2,0,IntPtr.Zero)) {
                if(handle.IsInvalid) {
                    if(!path.StartsWith(@"\\") && new DriveInfo(Path.GetPathRoot(path)).DriveFormat=="NTFS")
                        throw new IOException("无法保存文件来源标记");
                    return;
                }
                using(var stream=new FileStream(handle,FileAccess.Write)) {
                    var mark=Encoding.ASCII.GetBytes("[ZoneTransfer]\r\nZoneId=3\r\n");
                    stream.Write(mark,0,mark.Length);
                }
            }
        }
        public async Task<string> Download(string name,string folder,Action<string> report,CancellationToken token) {
            Directory.CreateDirectory(folder);
            string stem=name+" "+Version+(Sha==null?" Installer":IsArm?" arm64":" x64");
            int i=0;
            Func<string> candidate=()=>Path.Combine(folder,stem+(i==0?"":" ("+i+")")+Extension);
            while (File.Exists(candidate())) {
                token.ThrowIfCancellationRequested();
                report("检查本地文件");
                if (Valid(candidate())) return candidate();
                if(++i>200) throw new IOException("同名文件过多");
            }
            var temp=Path.Combine(folder,".onefetch-"+Guid.NewGuid().ToString("N")+Extension);
            try {
                using (var r=await Get(Url,token).ConfigureAwait(false))
                using (var source=await r.Content.ReadAsStreamAsync().ConfigureAwait(false))
                using (var output=new FileStream(temp,FileMode.CreateNew,FileAccess.Write,FileShare.None,131072,true)) {
                    long received=0, total=r.Content.Headers.ContentLength??Size;
                    var block=new byte[131072];
                    using(token.Register(()=>source.Dispose())) {
                        for(;;) {
                            int n=await source.ReadAsync(block,0,block.Length,token).ConfigureAwait(false);
                            if(n==0)break;
                            received+=n;
                            if(received>(Size>0?Size:Sha==null?32000000:1000000000)) throw new IOException("下载大小异常");
                            await output.WriteAsync(block,0,n,token).ConfigureAwait(false);
                            if(received/524288!=(received-n)/524288 || received==total)
                                report(total>0 ? (100*received/total)+" %" : (received/1000000)+" MB");
                        }
                    }
                }
                token.ThrowIfCancellationRequested();
                report("校验中");
                if(!Valid(temp))throw new IOException("安装包校验未通过");
                token.ThrowIfCancellationRequested();
                // 保留 Windows 对互联网下载文件的来源标记。
                MarkInternetFile(temp);
                var dest=candidate();
                File.Move(temp,dest);
                return dest;
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }

    internal static class Shell {
        public static string ReadPS(string command, string file=null) {
            string exe=Path.Combine(Environment.SystemDirectory,@"WindowsPowerShell\v1.0\powershell.exe");
            var options=new ProcessStartInfo(exe,"-NoProfile -NonInteractive -Command \""+command+"\"") {
                UseShellExecute=false, RedirectStandardOutput=true, RedirectStandardError=true, CreateNoWindow=true
            };
            // Do not load PowerShell 7 modules into Windows PowerShell 5.1 on build agents.
            options.EnvironmentVariables["PSModulePath"]=Path.Combine(Path.GetDirectoryName(exe),"Modules");
            if(file!=null) options.EnvironmentVariables["ONEFETCH_PACKAGE"]=file;
            using(var p=Process.Start(options)) {
                var output=p.StandardOutput.ReadToEndAsync();
                var errors=p.StandardError.ReadToEndAsync();
                if(!p.WaitForExit(30000)) { p.Kill(); throw new IOException("系统检查超时"); }
                if(p.ExitCode!=0) {
                    #if VERIFY
                    Console.Error.WriteLine(errors.Result.Substring(0,Math.Min(550,errors.Result.Length)));
                    #endif
                    throw new IOException("系统未能查询软件包信息");
                }
                return output.Result.Trim();
            }
        }
        public static void Open(string path) { Process.Start(new ProcessStartInfo(path){ UseShellExecute=true }); }
        public static async Task Upgrade(Product item) {
            string file=item.FilePath;
            if(!item.Latest.Valid(file))throw new IOException("安装前复核失败");
            var current=item.LocalVersion();
            if(current!=null && !Product.Newer(item.Latest.Version,current)) return;
            string target=file, args="";
            if(item.Id==0) args="/S";
            if(item.Id==1) { target=Path.Combine(Environment.SystemDirectory,"msiexec.exe"); args="/i \""+file+"\" /passive /norestart"; }
            if(item.Id==2 && current!=null) {
                string winget=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),@"Microsoft\WindowsApps\winget.exe");
                if(File.Exists(winget)) {
                    target=winget;
                    args="upgrade --id "+Package.StoreId+" --exact --source msstore";
                }
            }
            using(var process=Process.Start(new ProcessStartInfo(target,args) {UseShellExecute=true})) {
                if(process!=null) process.WaitForExit();
            }
            for(int n=0;n<8;n++) {
                string after=item.LocalVersion();
                if(after!=null && !Product.Newer(item.Latest.Version,after))return;
                await Task.Delay(1500).ConfigureAwait(false);
            }
            throw new IOException("未检测到新版，请查看安装程序或商店");
        }
    }
}
