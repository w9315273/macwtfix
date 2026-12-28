// 原子交换保证失败时旧版仍然完整.
import Darwin

guard CommandLine.arguments.count == 2 else { exit(2) }
if renamex_np(CommandLine.arguments[1], "MacWTFix.app/Contents", UInt32(RENAME_SWAP)) != 0 {
    perror("更新 MacWTFix 失败")
    exit(1)
}
