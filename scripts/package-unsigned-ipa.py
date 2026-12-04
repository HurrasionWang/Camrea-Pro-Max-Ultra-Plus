#!/usr/bin/env python3
"""Package an unsigned iPhone build so it can be signed on another device."""

import os
from pathlib import Path
import plistlib
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZIP_DEFLATED, ZipFile


def package(app: Path, output: Path) -> None:
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if "iPhoneOS" not in info.get("CFBundleSupportedPlatforms", []):
        sys.exit("需要 iPhone 真机构建，模拟器版本不能用于签名安装。")
    if info.get("MinimumOSVersion") != "26.0":
        sys.exit("构建的最低系统版本与工程设定的 iOS 26.0 不一致。")
    executable_name = info["CFBundleExecutable"]
    executable = app / executable_name
    if not executable.is_file() or not os.access(executable, os.X_OK):
        sys.exit("未找到可执行的 App 主程序。")
    if (app / "embedded.mobileprovision").exists() or (app / "_CodeSignature").exists():
        sys.exit("App 包含现有签名资料，请重新构建未签名版本。")
    architectures = subprocess.check_output(["xcrun", "lipo", "-archs", str(executable)], text=True).split()
    if "arm64" not in architectures:
        sys.exit("App 主程序缺少 iPhone 所需的 arm64 架构。")

    output.parent.mkdir(parents=True, exist_ok=True)
    prefix = Path("Payload") / app.name
    with TemporaryDirectory(dir=output.parent) as temporary:
        candidate = Path(temporary) / output.name
        with ZipFile(candidate, "w", compression=ZIP_DEFLATED) as archive:
            for path in sorted(app.rglob("*")):
                if path.is_file():
                    archive.write(path, (prefix / path.relative_to(app)).as_posix())
        with ZipFile(candidate) as archive:
            if archive.testzip() is not None:
                sys.exit("IPA 压缩内容校验失败。")
            entry = archive.getinfo((prefix / executable_name).as_posix())
            if not (entry.external_attr >> 16) & 0o111:
                sys.exit("IPA 中的 App 主程序缺少执行权限。")
        candidate.replace(output)
    print(f"已生成未签名 IPA：{output}")


if __name__ == "__main__":
    package(Path(sys.argv[1]), Path(sys.argv[2]))
