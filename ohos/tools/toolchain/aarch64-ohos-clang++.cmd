@echo off
"%OHOS_NATIVE%\llvm\bin\clang++.exe" -target aarch64-linux-ohos "--sysroot=%OHOS_NATIVE%\sysroot" -D__MUSL__ %*
