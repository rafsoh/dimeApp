package com.rafaelsoh.dime.ui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AppLockTest {
    private var time = 0L
    private val lock = AppLock { time }

    @Test fun opensStraightAwayWhenOff() {
        assertTrue(lock.locked)
        lock.update(enabled = false, graceSeconds = 0)
        assertFalse(lock.locked)
    }

    @Test fun locksAtOnceWithoutAGracePeriod() {
        lock.update(enabled = true, graceSeconds = 0)
        assertTrue(lock.locked)
        lock.unlocked()
        assertFalse(lock.locked)
        lock.lockIfExpired()
        assertTrue(lock.locked)
    }

    @Test fun staysOpenForTheGracePeriod() {
        lock.update(enabled = true, graceSeconds = 60)
        lock.unlocked()
        time = 59_000
        lock.lockIfExpired()
        assertFalse(lock.locked)
        time = 60_000
        lock.lockIfExpired()
        assertTrue(lock.locked)
    }

    @Test fun turningItOnAfterUnlockingDoesntLock() {
        lock.update(enabled = false, graceSeconds = 0)
        lock.unlocked()
        lock.update(enabled = true, graceSeconds = 0)
        assertFalse(lock.locked)
    }

    @Test fun thePhonesOwnPromptIsntLeaving() {
        lock.update(enabled = true, graceSeconds = 0)
        lock.unlocked()
        lock.authenticating = true
        lock.lockIfExpired()
        assertFalse(lock.locked)
    }
}
