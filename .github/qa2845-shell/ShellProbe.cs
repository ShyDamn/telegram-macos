using System;
using System.IO;
using System.Text.RegularExpressions;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Automation;
using System.Windows.Forms;
using System.Text;

static class ShellProbe {
    static void Require(bool condition, string message) {
        if (!condition) throw new InvalidOperationException(message);
    }

    static string Verdict(string trace) {
        var found = Regex.Match(trace, @"^QA2845 [0-9.]+ \w+ id=\d+ active=true order=\[(\d+)(\*?),(\d+)(\*?)\] key=(\d+) overlapHit=(\d+)$");
        if (!found.Success) return "inconclusive";
        var g = found.Groups;
        if (g[2].Value == g[4].Value || g[1].Value == g[3].Value || g[6].Value == "0") return "inconclusive";
        if (g[5].Value != (g[2].Value == "*" ? g[1].Value : g[3].Value)) return "inconclusive";
        if (g[6].Value != g[1].Value && g[6].Value != g[3].Value) return "inconclusive";
        return g[5].Value == g[6].Value ? "aligned" : "stale";
    }

    static void Test() {
        const string aligned = "QA2845 1.2 raised id=2 active=true order=[2*,1] key=2 overlapHit=2";
        const string stale = "QA2845 1.3 changed id=1 active=true order=[1,2*] key=2 overlapHit=1";
        Require(Verdict(aligned) == "aligned", "normal B return");
        Require(Verdict(stale) == "stale", "A still covers B");
        Require(Verdict(stale.Replace("true","false")) == "inconclusive", "inactive");
        Require(Verdict(stale.Replace("[1,", "[1*,")) == "inconclusive", "transient double focus");
        Require(Verdict(stale.Replace("Hit=1","Hit=0")) == "inconclusive", "no overlap");
        Require(Verdict("") == "inconclusive", "no trace");
        Require(Verdict(stale.Replace("Hit=1","Hit=9")) == "inconclusive", "third window");
        Require(Verdict(aligned.Replace("2*,1","2,1")) == "inconclusive", "no focus");
        Require(Verdict(stale.Replace("key=2","key=1")) == "inconclusive", "inconsistent key");
        Require(Verdict(stale.Replace("[1,","[2,")) == "inconclusive", "duplicate id");
        Console.WriteLine("Offline checks 10/10");
    }

    [StructLayout(LayoutKind.Explicit, Size=40)]
    struct Input {
        [FieldOffset(0)] public int type;
        [FieldOffset(8)] public short key;
        [FieldOffset(12)] public int keyFlags;
        [FieldOffset(20)] public int mouseFlags;
    }
    struct Point { public int x,y; }
    struct Box { public int left,top,right,bottom; }
    struct Gui {
        public int size,flags;
        public IntPtr active,focus,capture,menu,move,caret;
        public Box bounds;
    }
    delegate bool Visitor(IntPtr w,IntPtr p);
    [DllImport("user32")] static extern bool EnumWindows(Visitor visitor,IntPtr p);
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder name,int size);
    [DllImport("user32")] static extern IntPtr GetShellWindow();
    [DllImport("user32")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] static extern bool GetGUIThreadInfo(uint tid,ref Gui info);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32")] static extern IntPtr GetAncestor(IntPtr w,int flag);
    [DllImport("user32")] static extern uint SendInput(uint count,Input[] data,int size);
    [DllImport("user32")] static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [DllImport("user32")] static extern uint GetDpiForWindow(IntPtr w);
    [DllImport("user32")] static extern bool GetClientRect(IntPtr w,out Box bounds);
    [DllImport("user32")] static extern bool ClientToScreen(IntPtr w,ref Point point);
    [DllImport("user32")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32")] static extern IntPtr WindowFromPoint(Point point);
    [DllImport("kernel32")] static extern uint WTSGetActiveConsoleSessionId();

    static void Pause(int ms) {
        var clock = Stopwatch.StartNew();
        do { Application.DoEvents(); Thread.Sleep(25); } while (clock.ElapsedMilliseconds < ms);
    }

    static bool Focused(IntPtr window) {
        if (window == IntPtr.Zero || window != GetForegroundWindow()) return false;
        int pid;
        uint tid = GetWindowThreadProcessId(window,out pid);
        var gui = new Gui {size=Marshal.SizeOf(typeof(Gui))};
        return tid != 0 && GetGUIThreadInfo(tid,ref gui) && gui.active == window && GetAncestor(gui.focus,2) == window;
    }

    static void Expect(IntPtr window,string step) {
        int stable = 0;
        for (int i=0;i<160;i++) {
            Pause(50);
            if (Focused(window)) {
                if (++stable == 7) { Console.WriteLine("{0} foreground+focus={1}",step,window); return; }
            } else stable = 0;
        }
        throw new InvalidOperationException("No verified foreground and keyboard focus for "+step);
    }

    static void Send(IntPtr expected,params Input[] data) {
        Require(Focused(expected),"Unexpected foreground before input");
        Require(SendInput((uint)data.Length,data,40) == data.Length,"OS input incomplete");
    }
    static void Switch(IntPtr from, IntPtr to, int tabs, string step) {
        var keys = new System.Collections.Generic.List<Input>();
        keys.Add(new Input{type=1,key=18});
        for (int i=0;i<tabs;i++) {
            keys.Add(new Input{type=1,key=9});
            keys.Add(new Input{type=1,key=9,keyFlags=2});
        }
        keys.Add(new Input{type=1,key=18,keyFlags=2});
        Send(from,keys.ToArray());
        Expect(to,step);
    }

    static bool Within(IntPtr w, Point pt) {
        Box b;
        var origin = new Point();
        return GetClientRect(w,out b) && ClientToScreen(w,ref origin) && pt.x >= origin.x && pt.y >= origin.y && pt.x < origin.x+b.right && pt.y < origin.y+b.bottom;
    }
    static void Click(IntPtr w,Point pt,bool right) {
        Require(Focused(w) && Within(w,pt) && GetAncestor(WindowFromPoint(pt),2) == w,"Unexpected hit");
        Require(SetCursorPos(pt.x,pt.y),"Cursor failed");
        Pause(150);
        Require(GetAncestor(WindowFromPoint(pt),2) == w,"Hit changed before click");
        Send(w,new Input{mouseFlags=right?8:2},new Input{mouseFlags=right?16:4});
    }
    static void SetupClick(IntPtr w,int x,int y,bool right) {
        double scale = GetDpiForWindow(w)/96.0;
        var pt = new Point{x=(int)(scale*x),y=(int)(scale*y)};
        Require(ClientToScreen(w,ref pt),"No client origin");
        Click(w,pt,right);
    }

    sealed class Sample : IDisposable {
        readonly Process child = new Process();
        volatile string last = "";
        public void Start(string exe) {
            var home = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString("N")));
            var info = new ProcessStartInfo(exe,String.Format("--root \"{0}\" --sample \"{1}\"",home.CreateSubdirectory("profile"),home.CreateSubdirectory("media")));
            info.UseShellExecute=false;
            info.WorkingDirectory=Path.GetDirectoryName(exe);
            info.EnvironmentVariables["TG_ISOLATED_PROFILE"]=home.Name;
            info.EnvironmentVariables["TG_QA2845_TRACE"]="1";
            info.RedirectStandardError=true;
            child.StartInfo=info;
            child.ErrorDataReceived += delegate(object sender,DataReceivedEventArgs e) {
                if (e.Data != null && e.Data.StartsWith("QA2845 ")) { last=e.Data; Console.WriteLine(last); }
            };
            Require(child.Start(),"Sample launch failed");
            child.BeginErrorReadLine();
        }
        IntPtr Find(string expected) {
            var clock=Stopwatch.StartNew();
            do {
                Require(!child.HasExited,"Sample exited with no usable window");
                var result=IntPtr.Zero;
                EnumWindows(delegate(IntPtr w,IntPtr p) {
                    int pid;
                    GetWindowThreadProcessId(w,out pid);
                    if(pid!=child.Id || !IsWindowVisible(w)) return true;
                    var label=new StringBuilder(128);
                    GetWindowText(w,label,128);
                    if(label.ToString()!=expected) return true;
                    result=w;
                    return false;
                },IntPtr.Zero);
                if (result!=IntPtr.Zero) return result;
                Pause(300);
            } while(clock.Elapsed.TotalSeconds<90);
            throw new InvalidOperationException("Missing sample window "+expected);
        }
        Point Inspect(IntPtr w,string expected) {
            var root=AutomationElement.FromHandle(w);
            Require(root.Current.ProcessId==child.Id,"Foreign provider");
            string focus="";
            var pt=new Point();
            foreach(AutomationElement node in root.FindAll(TreeScope.Descendants,Condition.TrueCondition)) {
                var state=node.Current;
                if(state.ProcessId!=child.Id) continue;
                if(state.HasKeyboardFocus) focus=state.Name;
                if(state.ControlType==ControlType.Button && state.Name=="Search") {
                    var box=state.BoundingRectangle;
                    pt=new Point{x=(int)(box.X+box.Width/2),y=(int)(box.Y+box.Height/2)};
                }
            }
            Console.WriteLine("HWND={0} accessible focus={1}",w,focus);
            Require(focus==expected,"Unexpected accessibility focus");
            return pt;
        }
        static string KeyOf(string trace) {
            var key = Regex.Match(trace, @" active=true order=\[[^\]]+\] key=([1-9]\d*) overlapHit=");
            Require(key.Success,"No active application key window in trace");
            return key.Groups[1].Value;
        }
        public void Run(IntPtr other) {
            var a=Find("Telegram");
            Expect(a,"A");
            Pause(45000);
            SetupClick(a,118,195,false);
            Pause(30000);
            var keyA=KeyOf(last);
            SetupClick(a,116,265,true);
            Pause(1800);
            SetupClick(a,202,284,false);
            var b=Find("Alice Cooper @ Media");
            Expect(b,"B");
            Pause(10000);
            Inspect(b,"Write a message...");
            var keyB=KeyOf(last);
            Require(keyA!=keyB,"Expected different application windows");
            Switch(b,a,1,"B to A");
            Switch(a,b,1,"A to B");
            Pause(1800);
            Inspect(b,"Write a message...");
            string control=last;
            Console.WriteLine("Control: "+Verdict(control));
            Require(KeyOf(control)==keyB && Verdict(control)=="aligned","Intra-app switch did not settle on B");
            Switch(b,a,1,"B to A again");
            Switch(a,other,2,"A to other application");
            Pause(2000);
            Require(last.Contains(" active=false "),"No app deactivation observed");
            Switch(other,b,2,"other application to B");
            Pause(2200);
            var pt=Inspect(b,"Write a message...");
            string returned=last;
            string status=Verdict(returned);
            Console.WriteLine("After shell reactivation: "+status);
            Require(Within(a,pt),"Search outside the overlap");
            Console.WriteLine("Overlap point {0},{1}, hit={2}",pt.x,pt.y,GetAncestor(WindowFromPoint(pt),2));
            Click(b,pt,false);
            Pause(2500);
            Expect(b,"B first click");
            Inspect(b,"Search");
            Inspect(a,"");
            Require(KeyOf(returned)==keyB,"Application key window is not B");
            Require(status!="inconclusive","No settled overlap trace");
            Require(status!="stale","Application hit disagrees with key window");
        }
        public void Dispose() {
            try { if(!child.HasExited) { child.Kill(); child.WaitForExit(5000); } }
            finally { child.Dispose(); }
        }
    }

    static void Hosted(string[] args) {
        Require(args.Length==1 && Environment.GetEnvironmentVariable("GITHUB_ACTIONS")=="true"
            && Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")=="github-hosted"
            && Environment.GetEnvironmentVariable("RUNNER_ARCH")=="ARM64"
            && Environment.GetEnvironmentVariable("GITHUB_REPOSITORY")=="ShyDamn/telegram-macos","Hosted Windows 11 ARM runner required");
        int session=Process.GetCurrentProcess().SessionId;
        Require(session!=0 && session==WTSGetActiveConsoleSessionId() && Environment.UserInteractive && IntPtr.Size==8,"Missing console");
        Require(SetProcessDpiAwarenessContext(new IntPtr(-4)) && GetShellWindow()!=IntPtr.Zero,"Missing shell or DPI support");
        using(var helper=new Form{Text="Test",Width=280,Height=160})
        using(var client=new Sample()) {
            helper.Show();
            Expect(helper.Handle,"other application");
            client.Start(Path.GetFullPath(args[0]));
            client.Run(helper.Handle);
        }
    }
    [STAThread]
    static int Main(string[] args) {
        try {
            if (args.Length == 1 && args[0] == "--self-test") { Test(); return 0; }
            Hosted(args);
            return 0;
        } catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
    }
}
