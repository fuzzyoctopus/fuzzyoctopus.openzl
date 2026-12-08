using System;
using System.Buffers.Binary;
using System.IO;
using System.Security.Cryptography;

namespace FuzzyOctopus.OpenZl.NativeAssets.Tests;

public sealed class NativeAssetsTests
{
    private const ushort ImageFileMachineAmd64 = 0x8664;
    private const ushort ImageFileMachineArm64 = 0xAA64;
    private const ushort ElfMachineX8664 = 0x003E;

    [Test]
    public void WindowsX64AssetMatchesProvenanceAndPeMachine()
    {
        VerifyPeAsset("win-x64", "openzl.dll", ImageFileMachineAmd64);
    }

    [Test]
    public void WindowsArm64AssetMatchesProvenanceAndPeMachine()
    {
        VerifyPeAsset("win-arm64", "openzl.dll", ImageFileMachineArm64);
    }

    [Test]
    public void LinuxX64AssetMatchesProvenanceAndElfMachine()
    {
        string directory = Path.Combine(AppContext.BaseDirectory, "Resources", "linux-x64", "native");
        byte[] bytes = VerifyCommonAsset(directory, "linux-x64", "libopenzl.so");

        if (bytes.Length < 20 || bytes[0] != 0x7F || bytes[1] != (byte)'E' || bytes[2] != (byte)'L' || bytes[3] != (byte)'F')
            throw new InvalidDataException("libopenzl.so is not a valid ELF binary.");

        ushort machine = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(18, 2));
        if (machine != ElfMachineX8664)
            throw new InvalidDataException($"Expected ELF x86_64 machine (0x{ElfMachineX8664:X4}), found 0x{machine:X4}.");
    }

    private static void VerifyPeAsset(string rid, string fileName, ushort expectedMachine)
    {
        string directory = Path.Combine(AppContext.BaseDirectory, "Resources", rid, "native");
        byte[] bytes = VerifyCommonAsset(directory, rid, fileName);

        if (bytes.Length < 0x40 || bytes[0] != 0x4D || bytes[1] != 0x5A)
            throw new InvalidDataException($"{rid}/{fileName} is not a valid PE binary.");

        int peOffset = BinaryPrimitives.ReadInt32LittleEndian(bytes.AsSpan(0x3C, 4));
        if (peOffset < 0 || peOffset + 6 > bytes.Length)
            throw new InvalidDataException($"{rid}/{fileName} has an invalid PE header offset.");

        if (bytes[peOffset] != (byte)'P' || bytes[peOffset + 1] != (byte)'E' || bytes[peOffset + 2] != 0 || bytes[peOffset + 3] != 0)
            throw new InvalidDataException($"{rid}/{fileName} is missing PE signature.");

        ushort machine = BinaryPrimitives.ReadUInt16LittleEndian(bytes.AsSpan(peOffset + 4, 2));
        if (machine != expectedMachine)
            throw new InvalidDataException($"Expected PE machine 0x{expectedMachine:X4} for {rid}, found 0x{machine:X4}.");
    }

    private static byte[] VerifyCommonAsset(string directory, string rid, string fileName)
    {
        string binaryPath = Path.Combine(directory, fileName);
        if (!File.Exists(binaryPath))
            throw new FileNotFoundException($"Missing native asset for {rid}.", binaryPath);

        byte[] bytes = File.ReadAllBytes(binaryPath);
        string hash = Convert.ToHexStringLower(SHA256.HashData(bytes));
        string provenance = File.ReadAllText(Path.Combine(directory, "SOURCE.txt"));

        if (!provenance.Contains($"Runtime: {rid}", StringComparison.Ordinal))
            throw new InvalidDataException($"SOURCE.txt does not record Runtime: {rid}.");

        if (!provenance.Contains($"SHA256 ({fileName}): {hash}", StringComparison.Ordinal))
            throw new InvalidDataException($"Native binary for {rid} does not match its SHA256 in SOURCE.txt.");

        foreach (string license in new[] { "OpenZL.txt", "Zstandard.txt", "LZ4.txt" })
        {
            string licensePath = Path.Combine(directory, "licenses", license);
            if (!File.Exists(licensePath) || new FileInfo(licensePath).Length == 0)
                throw new InvalidDataException($"Missing or empty license file: {licensePath}");
        }

        return bytes;
    }
}
