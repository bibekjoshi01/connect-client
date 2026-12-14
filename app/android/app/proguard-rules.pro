# ONNX Runtime's native output conversion looks up Java classes and constructors
# by their original names. R8 cannot see these JNI references.
-keep class ai.onnxruntime.** { *; }
