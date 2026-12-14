// Disposition des événements qui se chevauchent en couloirs (EventLayout.lanes sur macOS).
import type { CachedEvent } from '$lib/model';

export interface Placed {
  event: CachedEvent;
  lane: number;
  laneCount: number;
}

export function lanes(events: CachedEvent[]): Placed[] {
  const sorted = [...events].sort((a, b) => a.start - b.start || a.end - b.end);
  const result: Placed[] = [];
  let cluster: { event: CachedEvent; lane: number }[] = [];
  let laneEnds: number[] = [];
  let clusterEnd = -Infinity;
  const flush = () => {
    const count = Math.max(laneEnds.length, 1);
    for (const item of cluster) result.push({ event: item.event, lane: item.lane, laneCount: count });
    cluster = [];
    laneEnds = [];
  };
  for (const event of sorted) {
    if (cluster.length && event.start >= clusterEnd) {
      flush();
      clusterEnd = -Infinity;
    }
    const free = laneEnds.findIndex((end) => end <= event.start);
    const lane = free === -1 ? laneEnds.length : free;
    laneEnds[lane] = event.end;
    cluster.push({ event, lane });
    clusterEnd = Math.max(clusterEnd, event.end);
  }
  flush();
  return result;
}
