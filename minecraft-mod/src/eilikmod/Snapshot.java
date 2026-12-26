package eilikmod;
/** What the mod knows about the player at one moment. Nothing here identifies the player or the server. */
public final class Snapshot {
    public boolean inWorld, dead, sleeping, burning, underwater, creeperHissing, monsterNear;
    public float health, maxHealth;
    public int food, level, monsters;
    public double x, y, z;
}
