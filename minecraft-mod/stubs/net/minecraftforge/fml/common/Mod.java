package net.minecraftforge.fml.common;
import java.lang.annotation.*;
/** Compile-time stand-in. The real one comes with the mod loader and this copy is not shipped. */
@Retention(RetentionPolicy.RUNTIME) @Target(ElementType.TYPE)
public @interface Mod { String value(); }
