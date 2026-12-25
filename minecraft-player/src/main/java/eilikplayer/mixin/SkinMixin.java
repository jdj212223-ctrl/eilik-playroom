package eilikplayer.mixin;

import eilikplayer.EilikClient;
import eilikplayer.EilikPlayer;
import net.minecraft.client.player.AbstractClientPlayer;
import net.minecraft.resources.ResourceLocation;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.Inject;
import org.spongepowered.asm.mixin.injection.callback.CallbackInfoReturnable;

@Mixin(AbstractClientPlayer.class)
abstract class SkinMixin {
    @Inject(method = "getSkinTextureLocation", at = @At("HEAD"), cancellable = true)
    private void eilik$skin(CallbackInfoReturnable<ResourceLocation> r) { if (EilikPlayer.ID.equals(((AbstractClientPlayer) (Object) this).getUUID())) r.setReturnValue(EilikClient.SKIN); }
    @Inject(method = "getModelName", at = @At("HEAD"), cancellable = true)
    private void eilik$model(CallbackInfoReturnable<String> r) { if (EilikPlayer.ID.equals(((AbstractClientPlayer) (Object) this).getUUID())) r.setReturnValue("default"); }
}
