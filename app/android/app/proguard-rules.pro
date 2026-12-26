# Keep JNI-referenced Android Keystore credential cipher class and methods.
-keep class dev.fira.fira_player.CredentialCipher { *; }

# Keep MainActivity external fun initRustAndroidContext JNI symbol intact.
-keep class dev.fira.fira_player.MainActivity { *; }

# Keep AndroidX Media3 ExoPlayer video/audio/subtitle renderers, extractors & MediaSession.
-keep class androidx.media3.exoplayer.** { *; }
-keep class androidx.media3.extractor.** { *; }
-keep class androidx.media3.session.** { *; }
-keep class androidx.media3.ui.** { *; }
