# FuzzyOctopus.OpenZl

Unified build and NuGet packaging of native [Meta OpenZL](https://github.com/facebook/openzl) libraries and C# P/Invoke bindings for **Windows x64**, **Windows ARM64**, and **Linux x64**.

Forked from [soenneker/soenneker.openzl.util](https://github.com/soenneker/soenneker.openzl.util), [soenneker/soenneker.openzl.windows](https://github.com/soenneker/soenneker.openzl.windows), and [soenneker/soenneker.openzl.linux](https://github.com/soenneker/soenneker.openzl.linux) to add first-class `win-arm64` support.

## Packages

| Package | Contents |
|---|---|
| `FuzzyOctopus.OpenZl.Util` | Managed P/Invoke wrapper (preserves the `Soenneker.OpenZl.Util` namespace/API for drop-in migration) + references to the Windows and Linux native packages. |
| `FuzzyOctopus.OpenZl.Windows` | Native `openzl.dll` for `win-x64` and `win-arm64`, plus provenance (`SOURCE.txt`) and third-party licenses. |
| `FuzzyOctopus.OpenZl.Linux` | Native `libopenzl.so` for `linux-x64`, plus provenance (`SOURCE.txt`) and third-party licenses. |

## Usage

Add GitHub Packages as a NuGet source (in `nuget.config` or via `dotnet nuget add source`):

```xml
<packageSources>
  <add key="github-fuzzyoctopus" value="https://nuget.pkg.github.com/fuzzyoctopus/index.json" />
</packageSources>
```

Then replace `Soenneker.OpenZl.Util` with `FuzzyOctopus.OpenZl.Util` in your `.csproj`:

```xml
<PackageReference Include="FuzzyOctopus.OpenZl.Util" Version="11.0.*" />
```

No C# code changes are required—the `Soenneker.OpenZl.Util` namespace and types are preserved.

## Updating Upstream OpenZL

Edit `openzl-upstream.json` to bump the pinned `facebook/openzl` commit SHA and push to `main` (or trigger the workflow manually via `workflow_dispatch`).
