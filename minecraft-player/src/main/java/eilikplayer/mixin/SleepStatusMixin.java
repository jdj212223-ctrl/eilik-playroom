package eilikplayer.mixin;

import eilikplayer.EilikPlayer;
import java.util.List;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.server.players.SleepStatus;
import org.spongepowered.asm.mixin.Mixin;
import org.spongepowered.asm.mixin.injection.At;
import org.spongepowered.asm.mixin.injection.ModifyVariable;

/** Eilik doesn't count when the game checks whether everyone is asleep, so nights can still be skipped. */
@Mixin(SleepStatus.class)
abstract class SleepStatusMixin {
    @ModifyVariable(method = "update", at = @At("HEAD"), argsOnly = true)
    private List<ServerPlayer> eilik$onlyPeople(List<ServerPlayer> all) { return all.stream().filter(p -> !(p instanceof EilikPlayer)).toList(); }
}
