# Backup records are (de)serialized with kotlinx.serialization.
-keepattributes *Annotation*, InnerClasses
-keepclassmembers @kotlinx.serialization.Serializable class com.rafaelsoh.dime.** {
    *** Companion;
    kotlinx.serialization.KSerializer serializer(...);
}
