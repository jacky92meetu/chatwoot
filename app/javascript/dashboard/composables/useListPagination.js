import { computed, ref, watch } from 'vue';

export const PAGE_SIZE_OPTIONS = [10, 20, 50, 100];
export const DEFAULT_PAGE_SIZE = 20;

export const readPageSize = storageKey => {
  try {
    const value = Number(localStorage.getItem(`ai_tools_page_size_${storageKey}`));
    return PAGE_SIZE_OPTIONS.includes(value) ? value : DEFAULT_PAGE_SIZE;
  } catch (error) {
    return DEFAULT_PAGE_SIZE;
  }
};

export const savePageSize = (size, storageKey = 'ai_settings') => {
  try {
    localStorage.setItem(`ai_tools_page_size_${storageKey}`, String(size));
  } catch (error) {
    // Storage can be unavailable; the size then only lasts for this view.
  }
};

// Client-side pagination. The page size is remembered per list in localStorage.
export const useListPagination = (items, storageKey) => {
  const page = ref(1);
  const perPage = ref(readPageSize(storageKey));

  const totalItems = computed(() => items.value.length);
  const totalPages = computed(() =>
    Math.max(1, Math.ceil(totalItems.value / perPage.value))
  );
  const pagedItems = computed(() => {
    const start = (page.value - 1) * perPage.value;
    return items.value.slice(start, start + perPage.value);
  });

  watch(perPage, value => {
    page.value = 1;
    savePageSize(value, storageKey);
  });
  watch(totalItems, () => {
    if (page.value > totalPages.value) page.value = totalPages.value;
  });

  return { page, perPage, totalItems, pagedItems };
};
