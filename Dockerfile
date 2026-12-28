# syntax=docker/dockerfile:1

# Use the patched .NET 8 SDK from Debian 12 and the patched .NET 10 SDK
# from Ubuntu 24.04 Noble for linux/amd64 and linux/arm64. Both supply
# compatible .NET installation trees; pin multi-platform manifests by digest.
# The .NET 10 SDK digest below is the 10.0.405 (10.0.16 runtime) Noble image.
FROM mcr.microsoft.com/dotnet/sdk:8.0.428-bookworm-slim@sha256:1b955f179b02df4f0eb5fadedaa898cbe44d620a64aab52eec72c8e91d1355b5 AS dotnet8

# This stage follows TARGETPLATFORM and provides the architecture-correct .NET 10
# muxer/runtime/SDK files copied into the final multi-architecture image.
FROM mcr.microsoft.com/dotnet/sdk:10.0-noble@sha256:20ea3ff66cb468380b277c332b64cf816a385e44179a11f43fbd9385de4b0f60 AS dotnet10

# The application itself is framework-dependent/architecture-neutral, so compile
# on BUILDPLATFORM to avoid emulating the SDK during the publish stage.
FROM --platform=$BUILDPLATFORM mcr.microsoft.com/dotnet/sdk:10.0-noble@sha256:20ea3ff66cb468380b277c332b64cf816a385e44179a11f43fbd9385de4b0f60 AS build

ARG PRODUCT_VERSION=0.0.0
ARG REPOSITORY_COMMIT=local

WORKDIR /src
COPY . .

RUN dotnet restore ./src/DotNetRepoInspector.Cli/DotNetRepoInspector.Cli.csproj \
    && dotnet publish ./src/DotNetRepoInspector.Cli/DotNetRepoInspector.Cli.csproj \
        --configuration Release \
        --no-restore \
        --output /out \
        /p:UseAppHost=false \
        /p:Version="${PRODUCT_VERSION}" \
        /p:RepositoryCommit="${REPOSITORY_COMMIT}"

# Use the minimal Microsoft runtime-deps image for the operating-system layer,
# then copy only the .NET installation required for SDK selection and MSBuild
# inspection. Noble avoids the Azure Linux package findings seen in the previous
# composition while preserving Microsoft's supported container baseline.
FROM mcr.microsoft.com/dotnet/runtime-deps:10.0.16-noble@sha256:14ef568e29509363c849d0817d7cce71220d0c8b14d30911546320c956c09329 AS final

# Refresh patched Ubuntu packages for CVE-2026-109518 and CVE-2026-136270.
# Ubuntu mirrors may retire superseded package revisions. Install the current
# candidates and enforce the original security floors instead of exact pins.
# Keep Hadolint's version-pin exception scoped to this minimum-version check.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get install --yes --no-install-recommends \
        apt \
        libc-bin \
        libc6 \
    && dpkg-query -W -f='${Package}=${Version}\n' apt libc-bin libc6 \
    && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' apt)" ge '2.8.4ubuntu0.1' \
    && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc-bin)" ge '2.39-0ubuntu8.13' \
    && dpkg --compare-versions "$(dpkg-query -W -f='${Version}' libc6)" ge '2.39-0ubuntu8.13' \
    && rm -rf /var/lib/apt/lists/*

COPY --from=dotnet10 /usr/share/dotnet/ /usr/share/dotnet/

# Preserve the repository's supported SDK matrix inside one image. The .NET 10
# SDK remains authoritative for the dotnet muxer; the serviced .NET 8 SDK is
# overlaid side-by-side and satisfies the repository's 8.0.100 + latestFeature
# fixture. Workloads themselves are outside the supported container contract, so
# only the documented first-run workload integrity check is skipped.
COPY --from=dotnet8 /usr/share/dotnet/host/ /usr/share/dotnet/host/
COPY --from=dotnet8 /usr/share/dotnet/packs/ /usr/share/dotnet/packs/
COPY --from=dotnet8 /usr/share/dotnet/sdk/ /usr/share/dotnet/sdk/
COPY --from=dotnet8 /usr/share/dotnet/sdk-manifests/ /usr/share/dotnet/sdk-manifests/
COPY --from=dotnet8 /usr/share/dotnet/shared/ /usr/share/dotnet/shared/

COPY --from=build /out/ /opt/dotnet-repo-inspector/

ENV DOTNET_CLI_HOME=/tmp/dotnet-home \
    DOTNET_NOLOGO=true \
    DOTNET_SKIP_FIRST_TIME_EXPERIENCE=true \
    DOTNET_CLI_TELEMETRY_OPTOUT=true \
    DOTNET_CLI_WORKLOAD_UPDATE_NOTIFY_DISABLE=true \
    DOTNET_SKIP_WORKLOAD_INTEGRITY_CHECK=true \
    NUGET_PACKAGES=/tmp/nuget/packages \
    NUGET_XMLDOC_MODE=skip \
    HOME=/tmp \
    XDG_RUNTIME_DIR=/tmp \
    XDG_CACHE_HOME=/tmp/.cache

# runtime-deps intentionally has no dotnet executable. Expose the copied muxer,
# remove optional SDK tooling outside the Inspector contract (.NET 8 formatting
# and .NET 10 JWT development tooling affected by CVE-2026-128145), and prepare
# the documented source/output mount points for the non-root app user.
RUN ln --symbolic /usr/share/dotnet/dotnet /usr/bin/dotnet \
    && rm -rf /usr/share/dotnet/sdk/8.0.*/DotnetTools/dotnet-format \
        /usr/share/dotnet/sdk/10.0.*/DotnetTools/dotnet-user-jwts \
    && mkdir --parents /repo /artifacts \
    && chown "$APP_UID:$APP_UID" /repo /artifacts

LABEL org.opencontainers.image.title="DotNetRepoInspector" \
      org.opencontainers.image.description="Deterministic inspection and classification of .NET repositories using evaluated MSBuild metadata." \
      org.opencontainers.image.source="https://github.com/rodri-oliveira-dev/DotNetRepoInspector" \
      org.opencontainers.image.documentation="https://github.com/rodri-oliveira-dev/DotNetRepoInspector/blob/main/docs/en/container.md" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.authors="Rodrigo de Oliveira"

WORKDIR /repo
USER $APP_UID

ENTRYPOINT ["dotnet", "/opt/dotnet-repo-inspector/DotNetRepoInspector.Cli.dll"]
