using System.ServiceProcess;

namespace Service4
{
    static class Program
    {
        static void Main(string[] args)
        {
            ServiceBase.Run(new Service1());
        }
    }
}