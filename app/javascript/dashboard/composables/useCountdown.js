import { computed, onBeforeUnmount, ref, watch } from 'vue';

const pad = n => String(n).padStart(2, '0');

export const formatCountdown = totalSeconds => {
  const left = Math.max(Math.ceil(totalSeconds), 0);
  const hours = Math.floor(left / 3600);
  const minutes = Math.floor((left % 3600) / 60);
  const seconds = left % 60;
  return hours > 0
    ? `${pad(hours)}:${pad(minutes)}:${pad(seconds)}`
    : `${pad(minutes)}:${pad(seconds)}`;
};

/**
 * Ticks every second towards a deadline. `seconds` is the time left as sent by
 * the server, so the user's own clock never matters. `onZero` runs once when it ends.
 */
export function useCountdown(seconds, onZero) {
  const remaining = ref(0);
  let endsAt = 0;
  let timer = null;

  const stop = () => {
    clearInterval(timer);
    timer = null;
  };

  const tick = () => {
    remaining.value = Math.max(Math.ceil((endsAt - Date.now()) / 1000), 0);
    if (remaining.value === 0) {
      stop();
      if (onZero) onZero();
    }
  };

  watch(
    () => Number(seconds.value) || 0,
    value => {
      stop();
      if (value <= 0) {
        remaining.value = 0;
        return;
      }
      endsAt = Date.now() + value * 1000;
      remaining.value = value;
      timer = setInterval(tick, 1000);
    },
    { immediate: true }
  );

  onBeforeUnmount(stop);

  return {
    remaining,
    active: computed(() => remaining.value > 0),
    text: computed(() => formatCountdown(remaining.value)),
  };
}
