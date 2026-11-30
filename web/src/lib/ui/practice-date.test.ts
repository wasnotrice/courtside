import { describe, expect, it } from 'vitest';
import { addDays, dayLabel } from './domain';

describe('the practice date', () => {
	it('steps a day at a time, across months, years and clock changes', () => {
		expect(addDays('2026-11-30', -1)).toBe('2026-11-29');
		expect(addDays('2026-11-30', 1)).toBe('2026-12-01');
		expect(addDays('2026-12-31', 1)).toBe('2027-01-01');
		expect(addDays('2027-03-01', -1)).toBe('2027-02-28');
		// US clocks change on 2026-11-01 and 2027-03-14.
		expect(addDays('2026-11-01', 1)).toBe('2026-11-02');
		expect(addDays('2027-03-15', -1)).toBe('2027-03-14');
	});

	it('names the day relative to today', () => {
		const today = '2026-11-30';
		expect(dayLabel('2026-11-30', today)).toBe('Today · Mon, Nov 30');
		expect(dayLabel('2026-11-29', today)).toBe('Yesterday · Sun, Nov 29');
		expect(dayLabel('2026-11-24', today)).toBe('Tue, Nov 24 · 6 days ago');
		expect(dayLabel('2026-12-01', today)).toBe('Tomorrow · Tue, Dec 1');
		expect(dayLabel('2026-12-04', today)).toBe('Fri, Dec 4 · in 4 days');
		expect(dayLabel('2025-11-30', today)).toBe('Sun, Nov 30, 2025 · 365 days ago');
	});
});
