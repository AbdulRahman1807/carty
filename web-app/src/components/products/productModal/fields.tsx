import { AlertCircle } from "lucide-react";

// The small pieces the product form's tabs share (ProductViewModal).

export function FieldError({ error }: { error?: string }) {
  if (!error) return null;
  return (
    <p className="mt-1 flex items-center gap-1 text-xs text-red-500">
      <AlertCircle className="h-3 w-3 shrink-0" />
      {error}
    </p>
  );
}

export function Label({ children }: { children: React.ReactNode }) {
  return (
    <p className="mb-1 text-[10px] font-semibold uppercase tracking-widest text-slate-400">
      {children}
    </p>
  );
}

export function SectionHeading({ children, icon }: { children: React.ReactNode; icon?: React.ReactNode }) {
  return (
    <div className="flex items-center gap-2.5 mb-5 group">
      {icon && <span className="text-primary-500 transition-transform group-hover:scale-110">{icon}</span>}
      <h3 className="text-sm font-display font-semibold text-slate-800 tracking-tight">{children}</h3>
      <span className="flex-1 h-px bg-gradient-to-r from-primary-100 to-transparent" />
    </div>
  );
}
