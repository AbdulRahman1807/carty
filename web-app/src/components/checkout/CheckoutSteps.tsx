import { CheckCircle2, Truck } from 'lucide-react';
import type { CheckoutStep } from '../../lib/checkout';

const STEPS = [
  { id: 'shipping' as CheckoutStep, label: 'Shipping', icon: Truck },
  { id: 'review' as CheckoutStep, label: 'Review', icon: CheckCircle2 },
];

/** The steps of checkout, with the current one marked and the finished ones ticked. */
export default function CheckoutSteps({ currentStep }: { currentStep: CheckoutStep }) {
  const currentStepIndex = STEPS.findIndex(s => s.id === currentStep);

  return (
    <div className="mb-10">
      <div className="flex items-center justify-center">
        {STEPS.map((step, index) => {
          const StepIcon = step.icon;
          const isActive = step.id === currentStep;
          const isCompleted = currentStepIndex > index;
          return (
            <div key={step.id} className="flex items-center">
              <div className="flex flex-col items-center">
                <div
                  className={`w-11 h-11 rounded-full flex items-center justify-center transition-all ${isCompleted
                    ? 'bg-emerald-500 text-white shadow-md shadow-emerald-100'
                    : isActive
                      ? 'bg-indigo-600 text-white shadow-md shadow-indigo-200'
                      : 'bg-gray-200 text-gray-400'
                    }`}
                >
                  {isCompleted ? (
                    <CheckCircle2 className="w-5 h-5" />
                  ) : (
                    <StepIcon className="w-5 h-5" />
                  )}
                </div>
                <span
                  className={`mt-2 text-xs font-bold ${isActive ? 'text-indigo-600' : isCompleted ? 'text-emerald-600' : 'text-gray-400'
                    }`}
                >
                  {step.label}
                </span>
              </div>
              {index < STEPS.length - 1 && (
                <div
                  className={`w-16 sm:w-24 h-1 mx-3 rounded-full transition-all ${isCompleted ? 'bg-emerald-400' : 'bg-gray-200'
                    }`}
                />
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
}
