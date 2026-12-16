# aiai-tweak

爱爱自己写的 iOS tweak（arm64 dylib）：悬浮球 + 面板，扫本进程内存里的 int32 值、筛选、改写。

## 文件

- `aiai.m` — 全部源码（悬浮球、面板、mach_vm_region 扫描、vm_read_overwrite 复核、vm_write 写入）
- `build.sh` — macOS 上一条命令编译

## 编译

在有 Xcode Command Line Tools 的 Mac 上：

```bash
bash build.sh
```

产出 `aiai.dylib`，用 LiveContainer / 越狱注入进目标 App（跟 iGameGod 那套一样的用法）。

云端编译：在仓库里加 `.github/workflows/build.yml`，macos-14 runner 上跑 `bash build.sh` 就能出 artifact。
