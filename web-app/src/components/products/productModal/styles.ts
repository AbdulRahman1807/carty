// The product form's input styles and status colours (ProductViewModal).

export const STATUS_CONFIG: Record<
  string,
  { label: string; dot: string; pill: string }
> = {
  active: {
    label: "Active",
    dot: "#22c55e",
    pill: "bg-emerald-50 text-emerald-700 border border-emerald-200",
  },
  draft: {
    label: "Draft",
    dot: "#f59e0b",
    pill: "bg-amber-50 text-amber-700 border border-amber-200",
  },
  inactive: {
    label: "Inactive",
    dot: "#94a3b8",
    pill: "bg-slate-100 text-slate-500 border border-slate-200",
  },
};

export const inputCls = (err?: boolean) =>
  `w-full rounded-xl border px-4 py-3 text-sm outline-hidden transition-all duration-300 focus:ring-4 focus:ring-offset-0 disabled:cursor-default disabled:border-slate-100 disabled:bg-slate-50/50 disabled:text-slate-500 shadow-xs ${
    err
      ? "border-rose-300 bg-rose-50/50 text-rose-900 placeholder:text-rose-400 focus:border-rose-500 focus:ring-rose-500/20 shadow-rose-100"
      : "border-slate-200 bg-white/50 backdrop-blur-xs text-slate-800 placeholder:text-slate-400 focus:border-primary-500 focus:ring-primary-500/20 hover:border-primary-300 hover:bg-white"
  }`;

export const selectCls = (err?: boolean) =>
  `w-full rounded-xl border px-4 py-3 text-sm outline-hidden appearance-none transition-all duration-300 focus:ring-4 focus:ring-offset-0 cursor-pointer disabled:cursor-default disabled:border-slate-100 disabled:bg-slate-50/50 disabled:text-slate-500 shadow-xs ${
    err
      ? "border-rose-300 bg-rose-50/50 text-rose-900 focus:border-rose-500 focus:ring-rose-500/20 shadow-rose-100"
      : "border-slate-200 bg-white/50 backdrop-blur-xs text-slate-800 focus:border-primary-500 focus:ring-primary-500/20 hover:border-primary-300 hover:bg-white"
  }`;
