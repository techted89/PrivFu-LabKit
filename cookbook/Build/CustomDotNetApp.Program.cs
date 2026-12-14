using System.ServiceProcess;

namespace CustomDotNetApp
{
    static class Program
    {
        static void Main(string[] args)
        {
            ServiceBase.Run(new Service1());
        }
    }
}