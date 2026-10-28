import { ToastContainer } from 'react-toastify';
import 'react-toastify/dist/ReactToastify.css';

export default function ToastProvider() {
    return (
        <ToastContainer
            position="top-right"
            autoClose={3000}
            hideProgressBar={false}
            newestOnTop
            closeOnClick
            rtl={false}
            pauseOnFocusLoss
            draggable
            pauseOnHover
            limit={3}
            theme="light"
            toastClassName="!bg-white !shadow-xl !rounded-lg"
            progressClassName="!bg-gradient-to-r !from-primary-600 !to-accent-600"
        />
    );
}
