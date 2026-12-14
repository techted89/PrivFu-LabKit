using System.ServiceProcess;

namespace Service3
{
    static class Program
    {
        static void Main(string[] args)
        {
            ServiceBase.Run(new Service1());
        }
    }
}