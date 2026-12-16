# 保护 sing-box libbox (gomobile) JNI 与 Go 桥接接口不被 R8 裁剪或混淆
-keep class io.nekohasekai.libbox.** { *; }
-keep class go.** { *; }
-dontwarn io.nekohasekai.libbox.**
-dontwarn go.**

# 保护天泉连接 Android VPN 服务与通道桥接类
-keep class com.tianquan.connect.** { *; }
