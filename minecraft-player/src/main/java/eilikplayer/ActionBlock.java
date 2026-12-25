package eilikplayer;

import net.minecraft.core.BlockPos;
import net.minecraft.core.Direction;
import net.minecraft.network.chat.Component;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.sounds.SoundEvents;
import net.minecraft.sounds.SoundSource;
import net.minecraft.util.RandomSource;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.InteractionResult;
import net.minecraft.world.entity.player.Player;
import net.minecraft.world.level.BlockGetter;
import net.minecraft.world.level.Level;
import net.minecraft.world.level.block.Block;
import net.minecraft.world.level.block.SoundType;
import net.minecraft.world.level.block.state.BlockBehaviour;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.level.block.state.StateDefinition;
import net.minecraft.world.level.block.state.properties.BlockStateProperties;
import net.minecraft.world.level.block.state.properties.BooleanProperty;
import net.minecraft.world.phys.BlockHitResult;

/** Gives a redstone pulse when Eilik uses it. For everyone else it does nothing. */
public final class ActionBlock extends Block {
    public static final BooleanProperty POWERED = BlockStateProperties.POWERED;
    public final String action;

    public ActionBlock(String action) {
        super(BlockBehaviour.Properties.of().strength(1.5f, 6).sound(SoundType.METAL).lightLevel(s -> s.getValue(POWERED) ? 12 : 3));
        this.action = action;
        registerDefaultState(stateDefinition.any().setValue(POWERED, false));
    }

    @Override protected void createBlockStateDefinition(StateDefinition.Builder<Block, BlockState> b) { b.add(POWERED); }

    @Override public InteractionResult use(BlockState s, Level l, BlockPos pos, Player p, InteractionHand hand, BlockHitResult hit) {
        if (hand != InteractionHand.MAIN_HAND) return InteractionResult.PASS;
        if (p instanceof EilikPlayer && l instanceof ServerLevel w) { fire(s, w, pos); return InteractionResult.CONSUME; }
        if (!l.isClientSide) p.displayClientMessage(Component.translatable("block.eilikplayer.only_eilik"), true);
        return InteractionResult.sidedSuccess(l.isClientSide);
    }

    private void fire(BlockState s, ServerLevel l, BlockPos pos) {
        if (!s.getValue(POWERED)) set(s, l, pos, true);
        l.scheduleTick(pos, this, 20);
        l.playSound(null, pos, SoundEvents.NOTE_BLOCK_BELL.value(), SoundSource.BLOCKS, 0.7f, 0.7f + 0.08f * Moves.ACTIONS.indexOf(action));
        l.sendParticles(Moves.particle(action), pos.getX() + 0.5, pos.getY() + 1.2, pos.getZ() + 0.5, 10, 0.3, 0.2, 0.3, 0.05);
    }

    private void set(BlockState s, Level l, BlockPos pos, boolean on) { l.setBlock(pos, s.setValue(POWERED, on), 3); }
    @Override public void tick(BlockState s, ServerLevel l, BlockPos pos, RandomSource r) { if (s.getValue(POWERED)) set(s, l, pos, false); }
    @Override public boolean isSignalSource(BlockState s) { return true; }
    @Override public int getSignal(BlockState s, BlockGetter l, BlockPos pos, Direction d) { return s.getValue(POWERED) ? 15 : 0; }
}
