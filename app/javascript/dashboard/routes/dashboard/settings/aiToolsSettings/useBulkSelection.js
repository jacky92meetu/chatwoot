import { computed, ref } from 'vue';

export const useBulkSelection = () => {
  const selectedIds = ref([]);
  const selectedCount = computed(() => selectedIds.value.length);
  const selectedSet = computed(() => new Set(selectedIds.value));
  const isSelected = id => selectedSet.value.has(String(id));

  const toggle = id => {
    const value = String(id);
    if (selectedSet.value.has(value)) {
      selectedIds.value = selectedIds.value.filter(item => item !== value);
    } else {
      selectedIds.value = [...selectedIds.value, value];
    }
  };

  const selectAll = ids => {
    selectedIds.value = [...new Set(ids.map(String))];
  };

  const clear = () => {
    selectedIds.value = [];
  };

  return { selectedIds, selectedCount, isSelected, toggle, selectAll, clear };
};
