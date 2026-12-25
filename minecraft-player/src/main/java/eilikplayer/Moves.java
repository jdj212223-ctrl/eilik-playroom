package eilikplayer;

import java.util.Comparator;
import java.util.List;
import net.minecraft.core.BlockPos;
import net.minecraft.core.particles.ParticleOptions;
import net.minecraft.core.particles.ParticleTypes;
import net.minecraft.core.Direction;
import net.minecraft.server.level.ServerLevel;
import net.minecraft.server.level.ServerPlayer;
import net.minecraft.util.Mth;
import net.minecraft.world.InteractionHand;
import net.minecraft.world.entity.Entity;
import net.minecraft.world.entity.LivingEntity;
import net.minecraft.world.entity.monster.Enemy;
import net.minecraft.world.entity.projectile.Snowball;
import net.minecraft.world.item.Item;
import net.minecraft.world.item.ItemStack;
import net.minecraft.world.item.Items;
import net.minecraft.world.level.block.state.BlockState;
import net.minecraft.world.phys.BlockHitResult;
import net.minecraft.world.phys.Vec3;

/** What the player does while the real Eilik is doing something. */
public final class Moves {
    public static final List<String> ACTIONS = List.of("walk", "happy", "angry", "sad", "dance", "sleep", "love", "laugh", "shoot", "fish", "gift", "magic", "friend");
    private final EilikPlayer me;
    private String was = "";
    private int since, nextGift, fear;
    private float way;
    private BlockPos goal;

    Moves(EilikPlayer me) { this.me = me; }

    static ParticleOptions particle(String action) {
        return switch (action) {
            case "happy", "friend" -> ParticleTypes.HAPPY_VILLAGER;
            case "angry" -> ParticleTypes.ANGRY_VILLAGER;
            case "sad", "fish" -> ParticleTypes.SPLASH;
            case "love", "gift" -> ParticleTypes.HEART;
            case "magic" -> ParticleTypes.WITCH;
            case "sleep" -> ParticleTypes.CLOUD;
            case "shoot" -> ParticleTypes.CRIT;
            default -> ParticleTypes.NOTE;
        };
    }

    void tick() {
        ServerLevel l = me.serverLevel();
        String a = me.action;
        if (!a.equals(was)) { was = a; since = 0; goal = null; hold(a); way = me.getYRot(); }
        since++;
        me.zza = 0; me.xxa = 0; me.setJumping(false); me.setShiftKeyDown(false); me.setSprinting(false);
        ServerPlayer friend = l.players().stream().filter(p -> !(p instanceof EilikPlayer) && !p.isSpectator()).min(Comparator.comparingDouble(me::distanceToSqr)).orElse(null);
        if (friend == null) {
            me.server.getPlayerList().getPlayers().stream().filter(p -> !(p instanceof EilikPlayer) && !p.isSpectator()).findFirst().ifPresent(me::goTo);
            return;
        }
        if (me.distanceToSqr(friend) > 40 * 40) { me.goTo(friend); return; }

        boolean falling = !me.onGround() && !me.isInWater() && me.getDeltaMovement().y < -0.6;       // a jump never gets this fast
        LivingEntity danger = a.equals("angry") || a.equals("shoot") ? null : threat(friend);          // then it fights instead
        if (falling || danger != null) fear = 20; else if (fear > 0) fear--;
        Screen.scared(fear > 0);
        if (falling) {                          // like the real one when it is lifted up
            if (since % 3 == 0) me.swing(since % 6 == 0 ? InteractionHand.MAIN_HAND : InteractionHand.OFF_HAND, true);
            turn(me.getYRot() + (since % 2 == 0 ? 14 : -14), 40);
            if (since % 4 == 0) l.sendParticles(ParticleTypes.SPLASH, me.getX(), me.getY() + 2, me.getZ(), 4, 0.3, 0.2, 0.3, 0.1);
            return;
        }
        if (danger != null) {                   // runs, towards its friend when that is the safe way
            goal = null;
            Vec3 away = me.position().subtract(danger.position()).normalize(), home = friend.position().subtract(me.position());
            if (home.lengthSqr() > 4 && home.normalize().dot(away) > -0.2) away = away.add(home.normalize());
            walk(yawTo(me.position().add(away)), 1); me.setSprinting(true);
            if (since % 5 == 0) l.sendParticles(ParticleTypes.SPLASH, me.getX(), me.getY() + 2, me.getZ(), 3, 0.3, 0.1, 0.3, 0.1);
            return;
        }

        if (me.swing) {                         // the real arm just moved
            me.swing = false;
            me.swing(InteractionHand.MAIN_HAND, true);
            LivingEntity e = enemy(4);
            if (e != null) me.attack(e);
        }
        if (since % 100 == 5) goal = nearestBlock(a);
        if (goal != null && toBlock(a)) return;

        boolean far = me.distanceToSqr(friend) > 14 * 14;
        switch (a) {
            case "walk", "happy" -> {
                if (far) way = yawTo(friend.position()); else if (since % 80 == 0) way += (me.getRandom().nextFloat() - 0.5f) * 160;
                way += (float) me.body * 3;     // the real body turns the walk
                walk(way, 0.6f);
                if (a.equals("happy") && since % 12 == 0) me.setJumping(true);
            }
            case "friend", "love" -> { if (me.distanceToSqr(friend) > 9) walk(yawTo(friend.position()), 0.8f); else face(friend.getEyePosition()); }
            case "angry" -> {
                LivingEntity e = enemy(16);
                if (e == null) { face(friend.getEyePosition()); if (since % 10 == 0) me.swing(InteractionHand.MAIN_HAND, true); }
                else if (me.distanceToSqr(e) > 6) { walk(yawTo(e.position()), 1); me.setSprinting(true); }
                else { face(e.getEyePosition()); if (me.getAttackStrengthScale(0) >= 1) { me.attack(e); me.swing(InteractionHand.MAIN_HAND, true); } }
            }
            case "sad" -> { me.setShiftKeyDown(true); turn(me.getYRot(), 50); }
            case "dance" -> { turn(me.getYRot() + 24, 0); me.setShiftKeyDown(since / 5 % 2 == 0); me.setJumping(since % 20 == 0); if (since % 6 == 0) me.swing(since % 12 == 0 ? InteractionHand.MAIN_HAND : InteractionHand.OFF_HAND, true); }
            case "laugh" -> { face(friend.getEyePosition()); me.setShiftKeyDown(since / 3 % 2 == 0); }
            case "shoot" -> {
                LivingEntity e = enemy(20);
                if (e != null) face(e.getEyePosition()); else turn(me.getYRot() + (float) me.body * 4, -10);
                if (since % 20 == 0) { Snowball s = new Snowball(l, me); s.shootFromRotation(me, me.getXRot(), me.getYRot(), 0, 1.5f, 1); l.addFreshEntity(s); me.swing(InteractionHand.MAIN_HAND, true); }
            }
            case "fish" -> { turn(me.getYRot(), 20); if (since % 60 == 0) me.swing(InteractionHand.MAIN_HAND, true); }
            case "gift" -> {
                face(friend.getEyePosition());
                if (me.tickCount >= nextGift && since > 20) { nextGift = me.tickCount + 1200; me.drop(new ItemStack(Items.COOKIE), false, true); me.swing(InteractionHand.MAIN_HAND, true); }
            }
            case "magic" -> { turn(me.getYRot() + 8, -20); if (since % 40 < 12) me.setDeltaMovement(me.getDeltaMovement().x, 0.18, me.getDeltaMovement().z); }
            default -> { }                      // sleep: lie still
        }
        if (!a.equals("walk") && since % 15 == 0) l.sendParticles(particle(a), me.getX(), me.getY() + 2.1, me.getZ(), 2, 0.3, 0.1, 0.3, 0.02);
    }

    private void hold(String a) {
        Item i = switch (a) { case "angry" -> Items.IRON_SWORD; case "shoot" -> Items.SNOWBALL; case "fish" -> Items.FISHING_ROD; case "love" -> Items.POPPY; case "gift" -> Items.COOKIE; case "magic" -> Items.BLAZE_ROD; default -> Items.AIR; };
        me.setItemInHand(InteractionHand.MAIN_HAND, new ItemStack(i));
    }

    /** Walks to the action's own block and uses it. Returns true while busy with that. */
    private boolean toBlock(String a) {
        BlockState s = me.level().getBlockState(goal);
        if (!(s.getBlock() instanceof ActionBlock b) || !b.action.equals(a)) { goal = null; return false; }
        Vec3 c = Vec3.atCenterOf(goal);
        if (me.getEyePosition().distanceToSqr(c) > 9) {
            if (since % 100 == 95) { goal = null; return false; }       // can't get there
            walk(yawTo(c), 0.7f);
            return true;
        }
        face(c);
        me.gameMode.useItemOn(me, me.level(), ItemStack.EMPTY, InteractionHand.MAIN_HAND, new BlockHitResult(c, Direction.UP, goal, false));
        me.swing(InteractionHand.MAIN_HAND, true);
        goal = null;
        return false;
    }

    private BlockPos nearestBlock(String a) {
        ActionBlock want = EilikMod.BLOCKS.get(a);
        return BlockPos.findClosestMatch(me.blockPosition(), 10, 3, p -> me.level().getBlockState(p).is(want)).map(BlockPos::immutable).orElse(null);
    }
    /** A monster close enough to be scary: within 8 blocks of Eilik, or 5 of its friend. */
    private LivingEntity threat(ServerPlayer friend) {
        LivingEntity e = enemy(13);
        return e != null && (me.distanceToSqr(e) < 64 || friend.distanceToSqr(e) < 25) ? e : null;
    }
    private LivingEntity enemy(double r) {
        return me.level().getEntitiesOfClass(LivingEntity.class, me.getBoundingBox().inflate(r, 4, r), e -> e instanceof Enemy && e.isAlive() && me.hasLineOfSight(e)).stream().min(Comparator.comparingDouble(me::distanceToSqr)).orElse(null);
    }
    private float yawTo(Vec3 v) { return (float) (Mth.atan2(v.z - me.getZ(), v.x - me.getX()) * Mth.RAD_TO_DEG) - 90; }
    private void walk(float yaw, float speed) {
        turn(yaw, 0);
        me.zza = speed;
        BlockPos ahead = BlockPos.containing(me.position().add(Vec3.directionFromRotation(0, yaw).scale(1.2)));
        if (me.onGround() && me.level().getBlockState(ahead).getCollisionShape(me.level(), ahead).isEmpty() && me.level().getBlockState(ahead.below()).getCollisionShape(me.level(), ahead.below()).isEmpty()
                && me.level().getBlockState(ahead.below(2)).getCollisionShape(me.level(), ahead.below(2)).isEmpty() && me.level().getBlockState(ahead.below(3)).getCollisionShape(me.level(), ahead.below(3)).isEmpty()) { me.zza = 0; way += 120; }   // a drop: turn round
        if (me.horizontalCollision || me.isInWater()) me.setJumping(true);
    }
    private void face(Vec3 v) { Vec3 d = v.subtract(me.getEyePosition()); turn(yawTo(v), (float) -(Mth.atan2(d.y, d.horizontalDistance()) * Mth.RAD_TO_DEG)); }
    /** The real head's turn is added on top of where the player looks. */
    private void turn(float yaw, float pitch) { me.setYRot(yaw); me.setXRot(pitch); me.setYBodyRot(yaw); me.setYHeadRot(yaw + (float) Mth.clamp(me.head, -1, 1) * 45); }
}
