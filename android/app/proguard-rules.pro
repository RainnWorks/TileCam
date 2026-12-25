# WebRTC is called from native code through JNI: keep it whole.
-keep class org.webrtc.** { *; }
-dontwarn org.webrtc.**
# Newer WebRTC builds bind their JNI through jni_zero.
-keep class org.jni_zero.** { *; }
-dontwarn org.jni_zero.**
