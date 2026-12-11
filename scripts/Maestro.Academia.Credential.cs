using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security;

namespace Maestro
{
    public static class AcademiaMoodleCredential
    {
        private const string Target = "ErvingMiranda.Maestro.Academia/MoodleToken";
        private const uint Generic = 1;      // CRED_TYPE_GENERIC
        private const uint LocalMachine = 2; // CRED_PERSIST_LOCAL_MACHINE (current user)
        private const int NotFound = 1168;    // ERROR_NOT_FOUND
        private const int MaxBlobBytes = 5 * 512;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        private struct Credential
        {
            public uint Flags;
            public uint Type;
            public string TargetName;
            public string Comment;
            public System.Runtime.InteropServices.ComTypes.FILETIME LastWritten;
            public uint CredentialBlobSize;
            public IntPtr CredentialBlob;
            public uint Persist;
            public uint AttributeCount;
            public IntPtr Attributes;
            public string TargetAlias;
            public string UserName;
        }

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern bool CredWriteW(ref Credential credential, uint flags);

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern bool CredReadW(string target, uint type, uint flags, out IntPtr credential);

        [DllImport("advapi32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
        private static extern bool CredDeleteW(string target, uint type, uint flags);

        [DllImport("advapi32.dll", ExactSpelling = true)]
        private static extern void CredFree(IntPtr buffer);

        public static bool TryWrite(SecureString token, string endpointBinding)
        {
            return TryWrite(Target, token, endpointBinding);
        }

        public static bool TryWriteMobile(SecureString token, string binding)
        {
            return TryWrite(MobileTarget(binding), token, binding);
        }

        public static SecureString ReadMobile(string binding)
        {
            return Read(MobileTarget(binding), binding);
        }

        private static string MobileTarget(string binding)
        {
            if (String.IsNullOrEmpty(binding))
                throw new ArgumentException("Missing Moodle mobile session binding.");
            return Target + "/Mobile/" + binding;
        }

        private static bool TryWrite(string target, SecureString token, string endpointBinding)
        {
            if (String.IsNullOrEmpty(endpointBinding))
                throw new ArgumentException("Missing Moodle endpoint binding.");

            if (token == null || token.Length == 0 || token.Length > MaxBlobBytes / sizeof(char))
                return false;

            int size = token.Length * sizeof(char);
            IntPtr blob = Marshal.SecureStringToBSTR(token);
            try
            {
                for (int offset = 0; offset < size; offset += sizeof(char))
                    if (!IsTokenCharacter(Marshal.ReadInt16(blob, offset)))
                        return false;

                var credential = new Credential
                {
                    Type = Generic,
                    TargetName = target,
                    Comment = endpointBinding,
                    CredentialBlobSize = (uint)size,
                    CredentialBlob = blob,
                    Persist = LocalMachine
                };
                if (!CredWriteW(ref credential, 0))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                return true;
            }
            finally
            {
                Marshal.ZeroFreeBSTR(blob);
            }
        }

        public static SecureString Read()
        {
            return Read(Target, null);
        }

        public static SecureString ReadBound(string endpointBinding)
        {
            if (String.IsNullOrEmpty(endpointBinding))
                throw new ArgumentException("Missing Moodle endpoint binding.");
            return Read(Target, endpointBinding);
        }

        private static SecureString Read(string target, string endpointBinding)
        {
            IntPtr buffer;
            if (!CredReadW(target, Generic, 0, out buffer))
            {
                int error = Marshal.GetLastWin32Error();
                if (error == NotFound)
                    return null;
                throw new Win32Exception(error);
            }

            try
            {
                var credential = (Credential)Marshal.PtrToStructure(buffer, typeof(Credential));
                uint size = credential.CredentialBlobSize;
                IntPtr blob = credential.CredentialBlob;
                if (size == 0 || size > MaxBlobBytes || blob == IntPtr.Zero)
                    throw new InvalidOperationException("Invalid Moodle credential blob.");

                try
                {
                    if (credential.Persist != LocalMachine || size % sizeof(char) != 0)
                        throw new InvalidOperationException("Invalid Moodle credential metadata.");

                    if (endpointBinding != null && !String.Equals(endpointBinding, credential.Comment, StringComparison.Ordinal))
                        return null;

                    var token = new SecureString();
                    try
                    {
                        for (int offset = 0; offset < size; offset += sizeof(char))
                        {
                            short character = Marshal.ReadInt16(blob, offset);
                            if (!IsTokenCharacter(character))
                                throw new InvalidOperationException("Invalid Moodle credential data.");
                            token.AppendChar((char)character);
                        }
                        token.MakeReadOnly();
                        return token;
                    }
                    catch
                    {
                        token.Dispose();
                        throw;
                    }
                }
                finally
                {
                    for (int offset = 0; offset < size; offset++)
                        Marshal.WriteByte(blob, offset, 0);
                }
            }
            finally
            {
                CredFree(buffer);
            }
        }

        public static bool Delete()
        {
            if (CredDeleteW(Target, Generic, 0))
                return true;
            int error = Marshal.GetLastWin32Error();
            if (error == NotFound)
                return false;
            throw new Win32Exception(error);
        }

        private static bool IsTokenCharacter(short character)
        {
            return character >= 33 && character <= 126;
        }
    }
}
