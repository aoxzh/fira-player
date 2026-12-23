# Keep JNI-referenced Android Keystore credential cipher class and methods.
-keep class dev.fira.fira_player.CredentialCipher { *; }

# Keep MainActivity external fun initRustAndroidContext JNI symbol intact.
-keep class dev.fira.fira_player.MainActivity { *; }
