package android.os;

import java.util.*;
import java.util.concurrent.*;

/** Workers post to the test's main thread. Only the test advances Android elapsed time. */
public final class Handler {
    private static final BlockingQueue<Runnable> ready = new LinkedBlockingQueue<>();
    private static final TreeMap<Long,List<Runnable>> later = new TreeMap<>();
    public Handler(Looper looper) {}
    public boolean post(Runnable task) { return ready.add(task); }
    public boolean postDelayed(Runnable task, long delay) {
        synchronized (later) { later.computeIfAbsent(SystemClock.now + delay, k -> new ArrayList<>()).add(task); }
        return true;
    }
    public void removeCallbacks(Runnable task) {
        ready.removeIf(r -> r == task);
        synchronized (later) { for (List<Runnable> tasks : later.values()) tasks.removeIf(r -> r == task); }
    }
    public static boolean runNext(long waitMillis) throws InterruptedException {
        Runnable task = ready.poll(waitMillis, TimeUnit.MILLISECONDS);
        if (task == null) return false;
        task.run();
        return true;
    }
    public static void advance(long millis) throws InterruptedException {
        synchronized (later) {
            SystemClock.now += millis;
            while (!later.isEmpty() && later.firstKey() <= SystemClock.now) ready.addAll(later.pollFirstEntry().getValue());
        }
        while (runNext(0)) { /* run due callbacks, including their immediate posts */ }
    }
}
