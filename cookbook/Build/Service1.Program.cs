using System.ServiceProcess;

namespace Service_1
{
    static class Program
    {
        static void Main(string[] args)
        {
            ServiceBase.Run(new Service1());
        }
    }
}