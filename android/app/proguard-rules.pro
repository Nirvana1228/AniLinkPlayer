# Keep plugin/native entry points used through Flutter embedding.
-keep class xyz.ezsky.anilink.anilink_player_demo.** { *; }
-keep class io.flutter.** { *; }
-keep class com.alexmercerind.** { *; }
-dontwarn io.flutter.embedding.**
