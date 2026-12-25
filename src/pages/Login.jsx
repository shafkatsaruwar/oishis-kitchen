import React, { useState } from 'react';
import { motion } from 'framer-motion';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { LogIn, UserPlus, Mail } from 'lucide-react';

import { backend } from '@/lib/backend';
import { useNavigate } from 'react-router-dom';
import { toast } from 'sonner';
import { createPageUrl } from '../utils';
import { isOnline } from '@/lib/offline';

export default function Login() {
  const navigate = useNavigate();
  const [tab, setTab] = useState('signin');
  const [loading, setLoading] = useState(false);
  const [emailSent, setEmailSent] = useState(false);

  const [formData, setFormData] = useState({
    name: '',
    email: '',
    password: '',
  });

  const redirectTo = new URLSearchParams(window.location.search).get('redirect') || createPageUrl('Home');

  const handleGoogleSignIn = async () => {
    if (!isOnline()) {
      toast.error('You are offline. Sign-in needs a network connection.');
      return;
    }
    const { error } = await backend.auth.signIn.social({
      provider: 'google',
      callbackURL: window.location.origin + redirectTo,
    });
    if (error) toast.error('Google sign-in failed. Please try again.');
  };

  const handleSignIn = async (e) => {
    e.preventDefault();
    if (!isOnline()) {
      toast.error('You are offline. Sign-in needs a network connection.');
      return;
    }
    setLoading(true);
    try {
      const { error } = await backend.auth.signIn.email({
        email: formData.email,
        password: formData.password,
      });
      if (error) throw new Error(error.message || 'Login failed. Check your email and password.');
      toast.success('Logged in!');
      // Reload so the app reads the new session on load.
      window.location.href = redirectTo;
    } catch (err) {
      toast.error(err.message || 'Login failed. Check your email and password.');
    } finally {
      setLoading(false);
    }
  };

  const handleSignUp = async (e) => {
    e.preventDefault();
    if (formData.password.length < 6) {
      toast.error('Password must be at least 6 characters.');
      return;
    }
    if (!isOnline()) {
      toast.error('You are offline. Sign-up needs a network connection.');
      return;
    }
    setLoading(true);
    try {
      const { data, error } = await backend.auth.signUp.email({
        email: formData.email,
        password: formData.password,
        name: formData.name,
        callbackURL: window.location.origin + '/login',
      });
      if (error) throw new Error(error.message || 'Sign up failed. Please try again.');
      if (!data?.session) {
        setEmailSent(true);
      } else {
        toast.success('Account created!');
        window.location.href = redirectTo;
      }
    } catch (err) {
      toast.error(err.message || 'Sign up failed. Please try again.');
    } finally {
      setLoading(false);
    }
  };

  if (emailSent) {
    return (
      <div className="min-h-screen bg-gradient-to-b from-gray-50 to-white flex items-center justify-center px-6">
        <motion.div
          initial={{ opacity: 0, scale: 0.9 }}
          animate={{ opacity: 1, scale: 1 }}
          className="text-center max-w-md"
        >
          <div className="inline-flex items-center justify-center w-20 h-20 bg-cyan-100 rounded-full mb-6">
            <Mail className="w-10 h-10 text-cyan-600" />
          </div>
          <h1 className="text-3xl font-bold text-gray-900 mb-4">Check Your Email</h1>
          <p className="text-lg text-gray-600 mb-6">
            We sent a confirmation link to <strong>{formData.email}</strong>. Click it to finish creating your account.
          </p>
          <Button variant="outline" onClick={() => setEmailSent(false)}>
            Back to Login
          </Button>
        </motion.div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-gradient-to-b from-gray-50 to-white flex items-center justify-center px-6 py-12">
      <motion.div
        initial={{ opacity: 0, y: 20 }}
        animate={{ opacity: 1, y: 0 }}
        className="w-full max-w-md"
      >
        <div className="text-center mb-8">
          <img src="/logo.png" alt="Oishi's Kitchen" className="w-20 h-20 object-contain mx-auto mb-4" />
          <h1 className="text-3xl font-bold text-gray-900">Oishi's Kitchen</h1>
          <p className="text-gray-600 mt-1">Sign in to track your orders</p>
        </div>

        <Card className="border-0 shadow-2xl">
          <CardContent className="p-8">
            <Button
              type="button"
              variant="outline"
              size="lg"
              onClick={handleGoogleSignIn}
              className="w-full border-gray-300 text-gray-700 hover:bg-gray-50 mb-4"
            >
              Continue with Google
            </Button>

            <div className="flex items-center gap-3 mb-4">
              <div className="flex-1 h-px bg-gray-200" />
              <span className="text-sm text-gray-400">or</span>
              <div className="flex-1 h-px bg-gray-200" />
            </div>

            {/* Tab switcher */}
            <div className="flex rounded-lg border border-gray-200 overflow-hidden mb-6">
              <button
                onClick={() => setTab('signin')}
                className={`flex-1 py-2 text-sm font-semibold transition-colors ${
                  tab === 'signin' ? 'bg-cyan-600 text-white' : 'bg-white text-gray-600 hover:bg-gray-50'
                }`}
              >
                Sign In
              </button>
              <button
                onClick={() => setTab('signup')}
                className={`flex-1 py-2 text-sm font-semibold transition-colors border-l border-gray-200 ${
                  tab === 'signup' ? 'bg-cyan-600 text-white' : 'bg-white text-gray-600 hover:bg-gray-50'
                }`}
              >
                Create Account
              </button>
            </div>

            {tab === 'signin' ? (
              <form onSubmit={handleSignIn} className="space-y-4">
                <div>
                  <Label htmlFor="email">Email</Label>
                  <Input
                    id="email"
                    type="email"
                    required
                    value={formData.email}
                    onChange={(e) => setFormData({ ...formData, email: e.target.value })}
                    placeholder="your@email.com"
                    className="mt-1"
                  />
                </div>
                <div>
                  <Label htmlFor="password">Password</Label>
                  <Input
                    id="password"
                    type="password"
                    required
                    value={formData.password}
                    onChange={(e) => setFormData({ ...formData, password: e.target.value })}
                    placeholder="Your password"
                    className="mt-1"
                  />
                </div>
                <Button
                  type="submit"
                  size="lg"
                  disabled={loading}
                  className="w-full bg-gradient-to-r from-cyan-600 to-blue-700 hover:from-cyan-700 hover:to-blue-800"
                >
                  <LogIn className="w-4 h-4 mr-2" />
                  {loading ? 'Signing in...' : 'Sign In'}
                </Button>
              </form>
            ) : (
              <form onSubmit={handleSignUp} className="space-y-4">
                <div>
                  <Label htmlFor="name">Full Name</Label>
                  <Input
                    id="name"
                    required
                    value={formData.name}
                    onChange={(e) => setFormData({ ...formData, name: e.target.value })}
                    placeholder="Your full name"
                    className="mt-1"
                  />
                </div>
                <div>
                  <Label htmlFor="signup-email">Email</Label>
                  <Input
                    id="signup-email"
                    type="email"
                    required
                    value={formData.email}
                    onChange={(e) => setFormData({ ...formData, email: e.target.value })}
                    placeholder="your@email.com"
                    className="mt-1"
                  />
                </div>
                <div>
                  <Label htmlFor="signup-password">Password</Label>
                  <Input
                    id="signup-password"
                    type="password"
                    required
                    value={formData.password}
                    onChange={(e) => setFormData({ ...formData, password: e.target.value })}
                    placeholder="Min. 6 characters"
                    className="mt-1"
                  />
                </div>
                <Button
                  type="submit"
                  size="lg"
                  disabled={loading}
                  className="w-full bg-gradient-to-r from-cyan-600 to-blue-700 hover:from-cyan-700 hover:to-blue-800"
                >
                  <UserPlus className="w-4 h-4 mr-2" />
                  {loading ? 'Creating account...' : 'Create Account'}
                </Button>
              </form>
            )}

            <p className="text-xs text-gray-500 text-center mt-4">
              Guest checkout is available — login is optional for ordering.
            </p>
          </CardContent>
        </Card>
      </motion.div>
    </div>
  );
}
