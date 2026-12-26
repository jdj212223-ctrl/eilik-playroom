package eilikmod;

import java.lang.reflect.Field;
import java.lang.reflect.Method;

/**
 * Reads the player's state. Minecraft's names differ by version and loader, so each is looked up when the game starts:
 * Fabric up to 1.21.11 uses class_/method_/field_ names, Forge 1.20.x uses m_/f_ names, and everything else the real names.
 * It only reads. It changes nothing in the game.
 */
public final class Game {
    private final ClassLoader loader;
    private final Method getInstance, getHealth, getMaxHealth, isSleeping, isOnFire, isUnderWater, getX, getY, getZ, getFoodData, getFoodLevel, entities, getSwellDir;
    private final Field player, level, experienceLevel;
    private final Class<?> creeper, enemy;

    public Game(ClassLoader loader) throws ReflectiveOperationException {
        this.loader = loader;
        Class<?> mc = type("class_310", "client.Minecraft"), living = type("class_1309", "world.entity.LivingEntity"), entity = type("class_1297", "world.entity.Entity"),
                 human = type("class_1657", "world.entity.player.Player"), foodData = type("class_1702", "world.food.FoodData"), clientLevel = type("class_638", "client.multiplayer.ClientLevel");
        creeper = type("class_1548", "world.entity.monster.Creeper");
        enemy = type("class_1569", "world.entity.monster.Enemy");
        getInstance = method(mc, "method_1551", "m_91087_", "getInstance");
        player = field(mc, "field_1724", "f_91074_", "player");
        level = field(mc, "field_1687", "f_91073_", "level");
        getHealth = method(living, "method_6032", "m_21223_", "getHealth");
        getMaxHealth = method(living, "method_6063", "m_21233_", "getMaxHealth");
        isSleeping = method(living, "method_6113", "m_5803_", "isSleeping");
        isOnFire = method(entity, "method_5809", "m_6060_", "isOnFire");
        isUnderWater = method(entity, "method_5869", "m_5842_", "isUnderWater");
        getX = method(entity, "method_23317", "m_20185_", "getX");
        getY = method(entity, "method_23318", "m_20186_", "getY");
        getZ = method(entity, "method_23321", "m_20189_", "getZ");
        experienceLevel = field(human, "field_7520", "f_36078_", "experienceLevel");
        getFoodData = method(human, "method_7344", "m_36324_", "getFoodData");
        getFoodLevel = method(foodData, "method_7586", "m_38702_", "getFoodLevel");
        entities = method(clientLevel, "method_18112", "m_104735_", "entitiesForRendering");
        getSwellDir = method(creeper, "method_7007", "m_32310_", "getSwellDir");
    }

    private Class<?> type(String intermediary, String real) throws ClassNotFoundException {
        try { return Class.forName("net.minecraft." + real, false, loader); }
        catch (ClassNotFoundException e) { return Class.forName("net.minecraft." + intermediary, false, loader); }
    }

    private static Method method(Class<?> c, String... names) throws NoSuchMethodException {
        for (String n : names) try { return c.getMethod(n); } catch (NoSuchMethodException ignored) { }
        throw new NoSuchMethodException(c.getName() + "." + names[names.length - 1]);
    }

    private static Field field(Class<?> c, String... names) throws NoSuchFieldException {
        for (String n : names) try { return c.getField(n); } catch (NoSuchFieldException ignored) { }
        throw new NoSuchFieldException(c.getName() + "." + names[names.length - 1]);
    }

    /** The game itself, or null while it is still starting. It is also an Executor for its own main thread. */
    public Object client() throws ReflectiveOperationException { return getInstance.invoke(null); }

    /** Must run on the game's main thread. */
    public Snapshot read(Object client) throws ReflectiveOperationException {
        Snapshot s = new Snapshot();
        Object p = player.get(client), w = level.get(client);
        if (p == null || w == null) return s;
        s.inWorld = true;
        s.health = (float) getHealth.invoke(p);
        s.maxHealth = (float) getMaxHealth.invoke(p);
        s.dead = s.health <= 0;
        s.sleeping = (boolean) isSleeping.invoke(p);
        s.burning = (boolean) isOnFire.invoke(p);
        s.underwater = (boolean) isUnderWater.invoke(p);
        s.level = experienceLevel.getInt(p);
        s.food = (int) getFoodLevel.invoke(getFoodData.invoke(p));
        double x = (double) getX.invoke(p), y = (double) getY.invoke(p), z = (double) getZ.invoke(p);
        s.x = x; s.y = y; s.z = z;
        for (Object e : (Iterable<?>) entities.invoke(w)) {
            if (!enemy.isInstance(e)) continue;
            double dx = (double) getX.invoke(e) - x, dy = (double) getY.invoke(e) - y, dz = (double) getZ.invoke(e) - z, d = dx * dx + dy * dy + dz * dz;
            if (d < 64) { s.monsterNear = true; s.monsters++; }
            if (d < 64 && creeper.isInstance(e) && (int) getSwellDir.invoke(e) > 0) s.creeperHissing = true;
        }
        return s;
    }
}
