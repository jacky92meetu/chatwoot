export const useAiSettingsUpdates = records => {
  const remove = ids => {
    const set = new Set(ids.map(String));
    records.value = records.value.filter(record => !set.has(String(record.id)));
  };

  const apply = (updated, matches = () => true) => {
    if (!updated?.id) return;
    const index = records.value.findIndex(
      record => String(record.id) === String(updated.id)
    );
    if (index === -1) return;
    if (!matches(updated)) {
      records.value.splice(index, 1);
      return;
    }
    records.value[index] = { ...records.value[index], ...updated };
  };

  const patchMany = (ids, patch) => {
    const set = new Set(ids.map(String));
    records.value = records.value.map(record =>
      set.has(String(record.id)) ? { ...record, ...patch } : record
    );
  };

  return { apply, remove, patchMany };
};
