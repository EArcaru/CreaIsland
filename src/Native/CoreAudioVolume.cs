using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CreaIsland.Native
{
    internal static class CoreAudioVolume {
        [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
        private class MMDeviceEnumeratorComObject {}

        [Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDeviceEnumerator {
            int NotImpl1();
            [PreserveSig]
            int GetDefaultAudioEndpoint(int dataFlow, int role, out IMMDevice ppDevice);
        }

        [Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IMMDevice {
            [PreserveSig]
            int Activate(ref Guid iid, int dwClsCtx, IntPtr pActivationParams, [MarshalAs(UnmanagedType.IUnknown)] out object ppInterface);
        }

        [Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
        private interface IAudioEndpointVolume {
            int RegisterControlChangeNotify(IntPtr pNotify);
            int UnregisterControlChangeNotify(IntPtr pNotify);
            int GetChannelCount(out uint pnChannelCount);
            int SetMasterVolumeLevel(float fLevelDB, ref Guid pguidEventContext);
            int SetMasterVolumeLevelScalar(float fLevel, ref Guid pguidEventContext);
            int GetMasterVolumeLevel(out float pfLevelDB);
            int GetMasterVolumeLevelScalar(out float pfLevel);
            int SetChannelVolumeLevel(uint nChannel, float fLevelDB, ref Guid pguidEventContext);
            int SetChannelVolumeLevelScalar(uint nChannel, float fLevel, ref Guid pguidEventContext);
            int GetChannelVolumeLevel(uint nChannel, out float pfLevelDB);
            int GetChannelVolumeLevelScalar(uint nChannel, out float pfLevel);
            int SetMute([MarshalAs(UnmanagedType.Bool)] bool bMute, ref Guid pguidEventContext);
            int GetMute(out bool pbMute);
        }

        [DllImport("user32.dll")]
        private static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);

        private static IAudioEndpointVolume GetEndpoint() {
            var enumerator = (IMMDeviceEnumerator)(new MMDeviceEnumeratorComObject());
            IMMDevice dev;
            if (enumerator.GetDefaultAudioEndpoint(0, 1, out dev) != 0 || dev == null) return null;
            Guid iid = typeof(IAudioEndpointVolume).GUID;
            object obj;
            if (dev.Activate(ref iid, 23, IntPtr.Zero, out obj) != 0 || obj == null) return null;
            return obj as IAudioEndpointVolume;
        }

        public static int StepVolume(int deltaPercent) {
            try {
                var ep = GetEndpoint();
                if (ep != null) {
                    float cur = 0.0f;
                    if (ep.GetMasterVolumeLevelScalar(out cur) == 0) {
                        int curPct = (int)Math.Round(cur * 100.0f);
                        int nextPct = Math.Max(0, Math.Min(100, curPct + deltaPercent));
                        Guid ctx = Guid.Empty;
                        if (deltaPercent > 0) {
                            bool isMuted;
                            if (ep.GetMute(out isMuted) == 0 && isMuted) {
                                ep.SetMute(false, ref ctx);
                            }
                        }
                        ep.SetMasterVolumeLevelScalar(nextPct / 100.0f, ref ctx);
                        return nextPct;
                    }
                }
            } catch (Exception ex) { Log.Once("Volumen", ex); }

            // Fallback via teclas multimedia VK_VOLUME_UP (0xAF) / VK_VOLUME_DOWN (0xAE)
            try {
                byte vk = (byte)(deltaPercent > 0 ? 0xAF : 0xAE);
                keybd_event(vk, 0, 0, UIntPtr.Zero);
                keybd_event(vk, 0, 2, UIntPtr.Zero);
            } catch (Exception ex) { Log.Once("Volumen", ex); }
            return -1;
        }
    }
}
