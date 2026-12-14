import Input from '../../ui/Input';
import { DEFAULT_GRIEVANCE_DESIGNATION } from '../../../lib/storeSettings';
import type { StorefrontLegal } from '../../../types/storefront';

interface Props {
  legal: StorefrontLegal;
  setLegal: (legal: StorefrontLegal) => void;
}

/** The grievance officer every e-commerce entity must name, with how to reach them. */
export default function GrievanceOfficerSection({ legal, setLegal }: Props) {
  const setOfficer = (change: NonNullable<StorefrontLegal['grievance_officer']>) =>
    setLegal({ ...legal, grievance_officer: { ...(legal.grievance_officer || {}), ...change } });
  return (
    <div className="space-y-4 pt-4 border-t">
      <div className="bg-primary-50/50 border border-primary-100 rounded-xl p-4 text-xs text-primary-950 space-y-1">
        <p className="font-semibold text-primary-900">
          Statutory Redressal Mechanism (Rule 4(4) of Consumer Protection (E-Commerce) Rules, 2020):
        </p>
        <p className="text-primary-800">
          Every e-commerce entity shall appoint a Grievance Officer and display their contact details prominently.
          Complaints must be acknowledged within <strong>48 hours</strong> and redressed within <strong>30 days</strong>.
        </p>
      </div>

      <div className="grid grid-cols-1 md:grid-cols-2 gap-6">
        <div>
          <Input
            label="Grievance Officer Full Name"
            required
            value={legal.grievance_officer?.name || ''}
            onChange={(e) => setOfficer({ name: e.target.value })}
            placeholder="e.g. Rajesh Kumar or Abdul Rahman"
          />
        </div>
        <div>
          <Input
            label="Designation"
            value={legal.grievance_officer?.designation || DEFAULT_GRIEVANCE_DESIGNATION}
            onChange={(e) => setOfficer({ designation: e.target.value })}
            placeholder="Consumer Grievance Redressal Officer"
          />
        </div>
        <div>
          <Input
            label="Grievance Email Address"
            type="email"
            required
            value={legal.grievance_officer?.email || ''}
            onChange={(e) => setOfficer({ email: e.target.value })}
            placeholder="grievance@yourdomain.com"
            helperText="If left empty, the customer-care email above is used."
          />
        </div>
        <div>
          <Input
            label="Grievance Telephone"
            type="tel"
            value={legal.grievance_officer?.phone || ''}
            onChange={(e) => setOfficer({ phone: e.target.value })}
            placeholder="+91 98765 43210"
          />
        </div>
        <div className="md:col-span-2">
          <Input
            label="Grievance Officer Physical Office Address"
            value={legal.grievance_officer?.address || ''}
            onChange={(e) => setOfficer({ address: e.target.value })}
            placeholder="Leave blank to default to registered office address above"
          />
        </div>
      </div>
    </div>
  );
}
