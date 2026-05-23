import React, { useEffect, useMemo, useState } from 'react'
import {
  BrowserRouter,
  Link,
  Navigate,
  Route,
  Routes,
  useNavigate,
  useParams,
} from 'react-router-dom'
import { hasSupabaseEnv, supabase } from './lib/supabase'

const requestCategories = ['학습', '준비물', '이동/심부름', '학교생활', '기타']
const categories = ['전체', ...requestCategories]
const urgencies = ['전체', '낮음', '보통', '높음']
const urgencyScore = { 낮음: 1, 보통: 2, 높음: 3 }

function usernameToEmail(username) {
  const safe = String(username || '').trim().toLowerCase().replace(/[^a-z0-9._-]/g, '')
  return `${safe}@helpmate.school`
}

function formatDate(value) {
  if (!value) return '-'
  return new Date(value).toLocaleString('ko-KR', {
    month: 'short',
    day: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  })
}

function containsUnsafeText(text) {
  const value = String(text || '').toLowerCase()
  const phoneRegex = /01[016789][-\s]?\d{3,4}[-\s]?\d{4}/
  const addressWords = ['집주소', '우리집', '아파트', '동 호', '번지', '주소']
  const badWords = ['욕설', '바보', '꺼져', '죽어']
  return phoneRegex.test(value) || [...addressWords, ...badWords].some((word) => value.includes(word))
}

function getBadge(helpCount = 0) {
  if (helpCount >= 10) return '헬프 마스터'
  if (helpCount >= 5) return '친절한 친구'
  if (helpCount >= 1) return '첫 도움 뱃지'
  return '도움 새싹'
}

function getHelpTemperature(helpCount = 0) {
  return (36.5 + Number(helpCount || 0) * 0.5).toFixed(1)
}

function normalizeRequest(row) {
  return {
    ...row,
    applications: row.applications || [],
    review: row.reviews?.[0] || null,
  }
}

function AppShell() {
  const [loading, setLoading] = useState(true)
  const [session, setSession] = useState(null)
  const [profile, setProfile] = useState(null)
  const [requests, setRequests] = useState([])
  const [notifications, setNotifications] = useState([])
  const [reports, setReports] = useState([])
  const [error, setError] = useState('')

  async function loadProfile(userId) {
    if (!userId || !supabase) return null
    const { data, error: profileError } = await supabase
      .from('profiles')
      .select('*')
      .eq('id', userId)
      .maybeSingle()

    if (profileError) throw profileError
    setProfile(data)
    return data
  }

  async function loadRequests() {
    if (!supabase) return
    const { data, error: requestError } = await supabase
      .from('help_requests')
      .select(`
        *,
        creator:profiles!help_requests_creator_id_fkey(id, username, name, grade, class_no, interests, role, help_count),
        accepted_helper:profiles!help_requests_accepted_helper_id_fkey(id, username, name, help_count),
        applications(
          id,
          helper_id,
          created_at,
          helper:profiles!applications_helper_id_fkey(id, username, name, help_count)
        ),
        reviews(id, reviewer_id, helper_id, rating, text, created_at)
      `)
      .order('created_at', { ascending: false })

    if (requestError) throw requestError
    setRequests((data || []).map(normalizeRequest))
  }

  async function loadNotifications(userId) {
    if (!userId || !supabase) return
    const { data, error: notificationError } = await supabase
      .from('notifications')
      .select('*')
      .eq('target_user_id', userId)
      .order('created_at', { ascending: false })

    if (notificationError) throw notificationError
    setNotifications(data || [])
  }

  async function loadReports() {
    if (!supabase || profile?.role !== 'admin') {
      setReports([])
      return
    }
    const { data, error: reportError } = await supabase
      .from('reports')
      .select(`
        *,
        request:help_requests(id, title, category, status, hidden),
        reporter:profiles!reports_reporter_id_fkey(id, name, username)
      `)
      .order('created_at', { ascending: false })

    if (reportError) throw reportError
    setReports(data || [])
  }

  async function refresh(userId = session?.user?.id) {
    if (!hasSupabaseEnv || !supabase) {
      setLoading(false)
      return
    }

    setError('')
    try {
      if (userId) {
        const loadedProfile = await loadProfile(userId)
        if (loadedProfile) {
          await Promise.all([loadRequests(), loadNotifications(userId)])
        }
      } else {
        setProfile(null)
        setRequests([])
        setNotifications([])
      }
    } catch (err) {
      console.error(err)
      setError(err.message || '데이터를 불러오는 중 오류가 발생했어요.')
    } finally {
      setLoading(false)
    }
  }

  useEffect(() => {
    if (!hasSupabaseEnv || !supabase) {
      setLoading(false)
      return
    }

    let mounted = true

    supabase.auth.getSession().then(async ({ data }) => {
      if (!mounted) return
      setSession(data.session)
      await refresh(data.session?.user?.id)
    })

    const { data: listener } = supabase.auth.onAuthStateChange(async (_event, nextSession) => {
      setSession(nextSession)
      if (nextSession?.user?.id) {
        await refresh(nextSession.user.id)
      } else {
        setProfile(null)
        setRequests([])
        setNotifications([])
        setReports([])
        setLoading(false)
      }
    })

    return () => {
      mounted = false
      listener.subscription.unsubscribe()
    }
  }, [])

  useEffect(() => {
    if (profile?.role === 'admin') loadReports()
  }, [profile?.role])

  const api = {
    loading,
    error,
    session,
    profile,
    requests,
    notifications,
    reports,
    isLoggedIn: Boolean(session?.user && profile),
    async login(username, password) {
      const { data, error: loginError } = await supabase.auth.signInWithPassword({
        email: usernameToEmail(username),
        password,
      })
      if (loginError) throw loginError
      await refresh(data.user.id)
    },
    async signup(form) {
      const username = form.username.trim().toLowerCase()
      const { data, error: signUpError } = await supabase.auth.signUp({
        email: usernameToEmail(username),
        password: form.password,
      })
      if (signUpError) throw signUpError
      if (!data.session) {
        throw new Error('회원가입은 되었지만 로그인 세션이 없어요. Supabase Auth 설정에서 이메일 확인을 꺼주세요.')
      }

      const { error: insertError } = await supabase.from('profiles').insert({
        id: data.user.id,
        username,
        name: form.name.trim(),
        grade: form.grade,
        class_no: form.classNo,
        interests: form.interests.length ? form.interests : ['기타'],
        role: 'student',
        help_count: 0,
      })
      if (insertError) throw insertError
      await refresh(data.user.id)
    },
    async logout() {
      await supabase.auth.signOut()
      setSession(null)
      setProfile(null)
      setRequests([])
      setNotifications([])
      setReports([])
    },
    async createRequest(form) {
      const { data, error: insertError } = await supabase
        .from('help_requests')
        .insert({
          creator_id: profile.id,
          title: form.title,
          category: form.category,
          urgency: form.urgency,
          help_time: form.helpTime,
          location: form.location,
          description: form.description,
          anonymous: form.anonymous,
          status: '모집 중',
          hidden: false,
        })
        .select('id')
        .single()
      if (insertError) throw insertError
      await loadRequests()
      return data.id
    },
    async applyHelp(request) {
      const { error: insertError } = await supabase.from('applications').insert({
        request_id: request.id,
        helper_id: profile.id,
      })
      if (insertError) throw insertError
      await supabase.from('notifications').insert({
        target_user_id: request.creator_id,
        message: `${profile.name}님이 당신의 도움 요청에 신청했습니다.`,
      })
      await Promise.all([loadRequests(), loadNotifications(profile.id)])
    },
    async acceptHelper(request, helperId) {
      const helper = request.applications.find((item) => item.helper_id === helperId)?.helper
      const { error: updateError } = await supabase
        .from('help_requests')
        .update({ status: '진행 중', accepted_helper_id: helperId })
        .eq('id', request.id)
      if (updateError) throw updateError
      await supabase.from('notifications').insert({
        target_user_id: helperId,
        message: `${profile.name}님이 당신의 도움을 수락했습니다.`,
      })
      await loadRequests()
      return helper?.name || '친구'
    },
    async completeHelp(request, review) {
      const { error: updateError } = await supabase
        .from('help_requests')
        .update({ status: '완료' })
        .eq('id', request.id)
      if (updateError) throw updateError

      const { error: reviewError } = await supabase.from('reviews').insert({
        request_id: request.id,
        reviewer_id: profile.id,
        helper_id: request.accepted_helper_id,
        rating: Number(review.rating),
        text: review.text || '도움을 받아서 고마웠어요!',
      })
      if (reviewError) throw reviewError

      const { error: rpcError } = await supabase.rpc('increment_help_count', {
        target_user: request.accepted_helper_id,
      })
      if (rpcError) throw rpcError

      await supabase.from('notifications').insert({
        target_user_id: request.accepted_helper_id,
        message: '도움이 완료되었습니다. 따뜻한 도움 고마워요!',
      })
      await refresh(profile.id)
    },
    async reportRequest(request, reason) {
      const { error: reportError } = await supabase.from('reports').insert({
        request_id: request.id,
        reporter_id: profile.id,
        reason,
      })
      if (reportError) throw reportError
    },
    async markNotificationsRead() {
      const { error: updateError } = await supabase
        .from('notifications')
        .update({ read: true })
        .eq('target_user_id', profile.id)
      if (updateError) throw updateError
      await loadNotifications(profile.id)
    },
    async adminHideRequest(requestId, hidden) {
      const { error: updateError } = await supabase.from('help_requests').update({ hidden }).eq('id', requestId)
      if (updateError) throw updateError
      await loadRequests()
    },
    async adminDeleteRequest(requestId) {
      const { error: deleteError } = await supabase.from('help_requests').delete().eq('id', requestId)
      if (deleteError) throw deleteError
      await loadRequests()
      await loadReports()
    },
    async adminResolveReport(reportId) {
      const { error: updateError } = await supabase.from('reports').update({ status: '처리됨' }).eq('id', reportId)
      if (updateError) throw updateError
      await loadReports()
    },
  }

  if (!hasSupabaseEnv) return <SetupMissing />

  return (
    <div className="min-h-screen bg-gradient-to-br from-sky-50 via-white to-emerald-50 text-slate-800">
      <Nav api={api} />
      <main className="mx-auto w-full max-w-6xl px-4 py-8">
        {api.error && <ErrorBox>{api.error}</ErrorBox>}
        {api.loading ? (
          <div className="rounded-[2rem] bg-white p-10 text-center font-bold shadow-sm">불러오는 중...</div>
        ) : (
          <Routes>
            <Route path="/" element={<Home api={api} />} />
            <Route path="/login" element={<Login api={api} />} />
            <Route path="/signup" element={<Signup api={api} />} />
            <Route path="/requests" element={api.isLoggedIn ? <RequestList api={api} /> : <Navigate to="/login" replace />} />
            <Route path="/requests/new" element={api.isLoggedIn ? <RequestCreate api={api} /> : <Navigate to="/login" replace />} />
            <Route path="/requests/:id" element={api.isLoggedIn ? <RequestDetail api={api} /> : <Navigate to="/login" replace />} />
            <Route path="/mypage" element={api.isLoggedIn ? <MyPage api={api} /> : <Navigate to="/login" replace />} />
            <Route path="/notifications" element={api.isLoggedIn ? <Notifications api={api} /> : <Navigate to="/login" replace />} />
            <Route path="/admin" element={api.profile?.role === 'admin' ? <Admin api={api} /> : <Navigate to="/" replace />} />
          </Routes>
        )}
      </main>
    </div>
  )
}

function SetupMissing() {
  return (
    <div className="min-h-screen bg-slate-950 p-6 text-white">
      <div className="mx-auto max-w-3xl rounded-[2rem] bg-white p-8 text-slate-900 shadow-2xl">
        <h1 className="text-3xl font-black">Supabase 환경변수가 필요해요</h1>
        <p className="mt-4 leading-7 text-slate-600">
          프로젝트 최상위 폴더에 <code className="rounded bg-slate-100 px-2 py-1">.env</code> 파일을 만들고 아래 값을 넣어주세요.
        </p>
        <pre className="mt-4 overflow-auto rounded-2xl bg-slate-900 p-4 text-sm text-emerald-200">{`VITE_SUPABASE_URL=https://YOUR_PROJECT_ID.supabase.co
VITE_SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_PUBLIC_KEY`}</pre>
        <p className="mt-4 leading-7 text-slate-600">
          Supabase Dashboard의 Project Settings → API에서 Project URL과 anon public key를 복사하면 됩니다.
          값을 넣은 뒤에는 개발 서버를 껐다가 다시 실행하세요.
        </p>
      </div>
    </div>
  )
}

function Nav({ api }) {
  const unreadCount = api.notifications.filter((notice) => !notice.read).length
  return (
    <header className="sticky top-0 z-20 border-b border-white/70 bg-white/80 backdrop-blur">
      <div className="mx-auto flex max-w-6xl items-center justify-between px-4 py-4">
        <Link to="/" className="flex items-center gap-2 font-black text-sky-700">
          <span className="grid h-10 w-10 place-items-center rounded-2xl bg-sky-100">🤝</span>
          <span>Help Mate</span>
        </Link>
        <nav className="flex flex-wrap items-center justify-end gap-2 text-sm font-semibold">
          {api.isLoggedIn && <Link className="rounded-full px-3 py-2 hover:bg-sky-50" to="/requests">도움 목록</Link>}
          {api.isLoggedIn ? (
            <>
              <Link className="rounded-full px-3 py-2 hover:bg-sky-50" to="/requests/new">요청하기</Link>
              <Link className="rounded-full px-3 py-2 hover:bg-sky-50" to="/notifications">
                알림 {unreadCount > 0 && <span className="rounded-full bg-rose-500 px-2 py-0.5 text-xs text-white">{unreadCount}</span>}
              </Link>
              <Link className="rounded-full px-3 py-2 hover:bg-sky-50" to="/mypage">마이페이지</Link>
              {api.profile?.role === 'admin' && <Link className="rounded-full px-3 py-2 hover:bg-amber-50" to="/admin">관리자</Link>}
              <button onClick={api.logout} className="rounded-full bg-slate-900 px-4 py-2 text-white hover:bg-slate-700">로그아웃</button>
            </>
          ) : (
            <>
              <Link className="rounded-full px-4 py-2 hover:bg-sky-50" to="/login">로그인</Link>
              <Link className="rounded-full bg-sky-600 px-4 py-2 text-white hover:bg-sky-700" to="/signup">회원가입</Link>
            </>
          )}
        </nav>
      </div>
    </header>
  )
}

function Home({ api }) {
  const recentRequests = api.requests.filter((request) => !request.hidden).slice(0, 3)
  return (
    <div className="space-y-10">
      <section className="grid gap-6 rounded-[2rem] bg-white p-8 shadow-xl shadow-sky-100 md:grid-cols-[1.3fr_0.7fr] md:p-12">
        <div className="space-y-6">
          <p className="inline-flex rounded-full bg-emerald-100 px-4 py-2 text-sm font-bold text-emerald-700">학교 친구들을 위한 도움 매칭 서비스</p>
          <h1 className="text-4xl font-black tracking-tight text-slate-900 md:text-6xl">Help Mate</h1>
          <p className="text-xl font-semibold text-slate-600">도움이 필요할 때, 친구가 곁에 있어요.</p>
          <p className="max-w-2xl leading-8 text-slate-500">이제 도움 요청 글과 신청 내역이 Supabase 데이터베이스에 저장돼서 친구들과 같은 데이터를 함께 볼 수 있어요.</p>
          <div className="flex flex-wrap gap-3">
            {api.isLoggedIn ? (
              <>
                <Link to="/requests/new" className="rounded-full bg-sky-600 px-6 py-3 font-bold text-white shadow-lg shadow-sky-200 hover:bg-sky-700">도움 요청하기</Link>
                <Link to="/requests" className="rounded-full bg-slate-100 px-6 py-3 font-bold text-slate-700 hover:bg-slate-200">도움 요청 목록 보기</Link>
              </>
            ) : (
              <>
                <Link to="/login" className="rounded-full bg-sky-600 px-6 py-3 font-bold text-white shadow-lg shadow-sky-200 hover:bg-sky-700">로그인</Link>
                <Link to="/signup" className="rounded-full bg-slate-100 px-6 py-3 font-bold text-slate-700 hover:bg-slate-200">회원가입</Link>
              </>
            )}
          </div>
        </div>
        <div className="grid place-items-center rounded-[2rem] bg-gradient-to-br from-sky-100 to-emerald-100 p-8 text-center">
          <div>
            <div className="text-7xl">💙</div>
            <p className="mt-4 text-lg font-black text-sky-800">작은 도움도 큰 힘이 돼요</p>
          </div>
        </div>
      </section>

      {api.isLoggedIn && (
        <section className="space-y-4">
          <div className="flex items-center justify-between">
            <h2 className="text-2xl font-black">최근 도움 요청</h2>
            <Link to="/requests" className="text-sm font-bold text-sky-700 hover:underline">전체 보기</Link>
          </div>
          {recentRequests.length ? (
            <div className="grid gap-4 md:grid-cols-3">{recentRequests.map((request) => <RequestCard key={request.id} request={request} />)}</div>
          ) : (
            <EmptyState />
          )}
        </section>
      )}
    </div>
  )
}

function Login({ api }) {
  const navigate = useNavigate()
  const [form, setForm] = useState({ username: '', password: '' })
  const [message, setMessage] = useState('')

  async function submit(event) {
    event.preventDefault()
    setMessage('')
    try {
      await api.login(form.username, form.password)
      navigate('/')
    } catch (err) {
      setMessage(err.message || '로그인에 실패했어요.')
    }
  }

  return (
    <AuthCard title="로그인" subtitle="회원가입한 아이디와 비밀번호로 로그인하세요.">
      <form onSubmit={submit} className="space-y-4">
        <Input label="아이디" value={form.username} onChange={(value) => setForm({ ...form, username: value })} />
        <Input label="비밀번호" type="password" value={form.password} onChange={(value) => setForm({ ...form, password: value })} />
        {message && <ErrorBox>{message}</ErrorBox>}
        <button className="w-full rounded-2xl bg-sky-600 py-3 font-black text-white hover:bg-sky-700">로그인</button>
      </form>
    </AuthCard>
  )
}

function Signup({ api }) {
  const navigate = useNavigate()
  const [form, setForm] = useState({ name: '', grade: '1', classNo: '1', username: '', password: '', passwordCheck: '', interests: [] })
  const [message, setMessage] = useState('')

  function toggleInterest(interest) {
    const has = form.interests.includes(interest)
    setForm({ ...form, interests: has ? form.interests.filter((item) => item !== interest) : [...form.interests, interest] })
  }

  async function submit(event) {
    event.preventDefault()
    setMessage('')
    if (!form.name || !form.username || !form.password) return setMessage('필수 항목을 모두 입력해주세요.')
    if (form.password !== form.passwordCheck) return setMessage('비밀번호 확인이 일치하지 않아요.')
    if (!/^[a-zA-Z0-9._-]+$/.test(form.username)) return setMessage('아이디는 영문, 숫자, 점, 밑줄, 하이픈만 사용할 수 있어요.')

    try {
      await api.signup(form)
      navigate('/')
    } catch (err) {
      setMessage(err.message || '회원가입에 실패했어요.')
    }
  }

  return (
    <AuthCard title="회원가입" subtitle="학교 친구들과 안전하게 도움을 주고받아요.">
      <form onSubmit={submit} className="space-y-4">
        <Input label="이름" value={form.name} onChange={(value) => setForm({ ...form, name: value })} />
        <div className="grid grid-cols-2 gap-3">
          <Input label="학년" value={form.grade} onChange={(value) => setForm({ ...form, grade: value })} />
          <Input label="반" value={form.classNo} onChange={(value) => setForm({ ...form, classNo: value })} />
        </div>
        <Input label="아이디" value={form.username} onChange={(value) => setForm({ ...form, username: value })} />
        <Input label="비밀번호" type="password" value={form.password} onChange={(value) => setForm({ ...form, password: value })} />
        <Input label="비밀번호 확인" type="password" value={form.passwordCheck} onChange={(value) => setForm({ ...form, passwordCheck: value })} />
        <div>
          <p className="mb-2 text-sm font-bold text-slate-600">관심 도움 분야</p>
          <div className="flex flex-wrap gap-2">
            {requestCategories.map((category) => (
              <button type="button" key={category} onClick={() => toggleInterest(category)} className={`rounded-full px-4 py-2 text-sm font-bold ${form.interests.includes(category) ? 'bg-sky-600 text-white' : 'bg-slate-100 text-slate-600'}`}>{category}</button>
            ))}
          </div>
        </div>
        {message && <ErrorBox>{message}</ErrorBox>}
        <button className="w-full rounded-2xl bg-sky-600 py-3 font-black text-white hover:bg-sky-700">가입하기</button>
      </form>
    </AuthCard>
  )
}

function RequestList({ api }) {
  const [query, setQuery] = useState('')
  const [category, setCategory] = useState('전체')
  const [urgency, setUrgency] = useState('전체')
  const [sort, setSort] = useState('최신순')

  const filtered = useMemo(() => {
    return api.requests
      .filter((request) => !request.hidden)
      .filter((request) => category === '전체' || request.category === category)
      .filter((request) => urgency === '전체' || request.urgency === urgency)
      .filter((request) => `${request.title} ${request.description}`.toLowerCase().includes(query.toLowerCase()))
      .sort((a, b) => (sort === '긴급도순' ? urgencyScore[b.urgency] - urgencyScore[a.urgency] : new Date(b.created_at) - new Date(a.created_at)))
  }, [api.requests, query, category, urgency, sort])

  return (
    <section className="space-y-6">
      <div className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="text-3xl font-black">도움 요청 목록</h1>
          <p className="mt-2 text-slate-500">친구들이 올린 도움 요청을 확인하고, 도와줄 수 있다면 신청해보세요.</p>
        </div>
        <Link to="/requests/new" className="rounded-full bg-sky-600 px-5 py-3 font-black text-white hover:bg-sky-700">도움 요청하기</Link>
      </div>
      <div className="grid gap-3 rounded-[2rem] bg-white p-4 shadow-sm md:grid-cols-4">
        <Input label="검색" value={query} onChange={setQuery} placeholder="제목이나 설명 검색" />
        <Select label="카테고리" value={category} onChange={setCategory} options={categories} />
        <Select label="긴급도" value={urgency} onChange={setUrgency} options={urgencies} />
        <Select label="정렬" value={sort} onChange={setSort} options={['최신순', '긴급도순']} />
      </div>
      {filtered.length ? <div className="grid gap-4 md:grid-cols-2 lg:grid-cols-3">{filtered.map((request) => <RequestCard key={request.id} request={request} />)}</div> : <EmptyState />}
    </section>
  )
}

function RequestCreate({ api }) {
  const navigate = useNavigate()
  const [warning, setWarning] = useState('')
  const [form, setForm] = useState({ title: '', category: '학습', urgency: '보통', helpTime: '', location: '', description: '', anonymous: false })

  async function submit(event) {
    event.preventDefault()
    setWarning('')
    const mergedText = Object.values(form).join(' ')
    if (!form.title || !form.helpTime || !form.location || !form.description) return setWarning('제목, 시간, 장소, 자세한 설명을 모두 입력해주세요.')
    if (containsUnsafeText(mergedText)) return setWarning('전화번호, 집주소, 욕설처럼 민감하거나 부적절한 표현이 포함되어 있어요. 내용을 수정해주세요.')

    try {
      const id = await api.createRequest(form)
      navigate(`/requests/${id}`)
    } catch (err) {
      setWarning(err.message || '도움 요청 작성에 실패했어요.')
    }
  }

  return (
    <section className="mx-auto max-w-3xl rounded-[2rem] bg-white p-8 shadow-xl shadow-sky-100">
      <h1 className="text-3xl font-black">도움 요청하기</h1>
      <p className="mt-2 rounded-2xl bg-sky-50 p-4 text-sm leading-6 text-sky-800">개인정보 보호를 위해 전화번호, 집주소 같은 민감한 정보는 쓰지 말아주세요.</p>
      <form onSubmit={submit} className="mt-6 space-y-4">
        <Input label="제목" value={form.title} onChange={(value) => setForm({ ...form, title: value })} />
        <div className="grid gap-3 md:grid-cols-2">
          <Select label="카테고리" value={form.category} onChange={(value) => setForm({ ...form, category: value })} options={requestCategories} />
          <Select label="긴급도" value={form.urgency} onChange={(value) => setForm({ ...form, urgency: value })} options={['낮음', '보통', '높음']} />
        </div>
        <div className="grid gap-3 md:grid-cols-2">
          <Input label="도움을 받고 싶은 시간" value={form.helpTime} onChange={(value) => setForm({ ...form, helpTime: value })} />
          <Input label="도움을 받고 싶은 장소" value={form.location} onChange={(value) => setForm({ ...form, location: value })} />
        </div>
        <label className="block">
          <span className="mb-2 block text-sm font-bold text-slate-600">자세한 설명</span>
          <textarea value={form.description} onChange={(event) => setForm({ ...form, description: event.target.value })} rows={6} className="w-full rounded-2xl border border-slate-200 bg-white px-4 py-3 outline-none transition focus:border-sky-400 focus:ring-4 focus:ring-sky-100" />
        </label>
        <label className="flex items-center gap-2 rounded-2xl bg-slate-50 p-4 font-bold text-slate-600">
          <input type="checkbox" checked={form.anonymous} onChange={(event) => setForm({ ...form, anonymous: event.target.checked })} className="h-5 w-5" /> 익명으로 요청하기
        </label>
        {warning && <ErrorBox>{warning}</ErrorBox>}
        <button className="w-full rounded-2xl bg-sky-600 py-3 font-black text-white hover:bg-sky-700">작성하기</button>
      </form>
    </section>
  )
}

function RequestDetail({ api }) {
  const { id } = useParams()
  const [reportReason, setReportReason] = useState('부적절한 내용')
  const [reviewText, setReviewText] = useState('')
  const [rating, setRating] = useState(5)
  const [message, setMessage] = useState('')
  const request = api.requests.find((item) => item.id === id)

  if (!request || request.hidden) return <EmptyState>요청 글을 찾을 수 없어요.</EmptyState>

  const isCreator = api.profile?.id === request.creator_id
  const alreadyApplied = request.applications.some((item) => item.helper_id === api.profile?.id)
  const canApply = !isCreator && request.status === '모집 중' && !alreadyApplied

  async function run(action, success) {
    setMessage('')
    try {
      const result = await action()
      setMessage(typeof success === 'function' ? success(result) : success)
    } catch (err) {
      setMessage(err.message || '처리 중 오류가 발생했어요.')
    }
  }

  return (
    <section className="grid gap-6 lg:grid-cols-[1fr_360px]">
      <article className="rounded-[2rem] bg-white p-8 shadow-xl shadow-sky-100">
        <div className="flex flex-wrap gap-2"><StatusBadge status={request.status} /><UrgencyBadge urgency={request.urgency} /><span className="rounded-full bg-sky-100 px-3 py-1 text-xs font-bold text-sky-700">{request.category}</span></div>
        <h1 className="mt-5 text-3xl font-black">{request.title}</h1>
        <div className="mt-5 grid gap-3 rounded-3xl bg-slate-50 p-5 text-sm text-slate-600 md:grid-cols-2">
          <p>👤 작성자: {request.anonymous ? '익명' : request.creator?.name || '알 수 없음'}</p>
          <p>🕒 작성 시간: {formatDate(request.created_at)}</p>
          <p>⏰ 희망 시간: {request.help_time}</p>
          <p>📍 장소: {request.location}</p>
        </div>
        <p className="mt-6 whitespace-pre-line leading-8 text-slate-700">{request.description}</p>
        {message && <p className="mt-6 rounded-2xl bg-emerald-50 p-4 text-sm font-bold text-emerald-700">{message}</p>}
        <div className="mt-8 flex flex-wrap gap-3">
          {canApply && <button onClick={() => run(() => api.applyHelp(request), '도움 신청이 완료되었어요.')} className="rounded-full bg-sky-600 px-6 py-3 font-black text-white hover:bg-sky-700">도와줄게요</button>}
          {alreadyApplied && !isCreator && <span className="rounded-full bg-slate-100 px-6 py-3 font-bold text-slate-600">이미 신청했어요</span>}
        </div>
        {isCreator && request.status === '진행 중' && !request.review && (
          <div className="mt-8 rounded-[1.5rem] border border-sky-100 bg-sky-50 p-5">
            <h2 className="text-xl font-black">도움 완료 처리</h2>
            <p className="mt-2 text-sm text-slate-500">도움을 받은 뒤 후기와 별점을 남겨주세요.</p>
            <div className="mt-4 grid gap-3 md:grid-cols-[120px_1fr]">
              <Select label="별점" value={rating} onChange={setRating} options={[1, 2, 3, 4, 5]} />
              <Input label="후기" value={reviewText} onChange={setReviewText} placeholder="친절하게 도와줘서 고마웠어요!" />
            </div>
            <button onClick={() => run(() => api.completeHelp(request, { rating, text: reviewText }), '완료 처리와 후기가 저장되었어요.')} className="mt-4 rounded-full bg-emerald-600 px-6 py-3 font-black text-white hover:bg-emerald-700">완료 처리</button>
          </div>
        )}
        {request.review && (
          <div className="mt-8 rounded-[1.5rem] bg-amber-50 p-5">
            <h2 className="font-black text-amber-800">남겨진 후기</h2>
            <p className="mt-2 text-amber-700">별점 {'⭐'.repeat(request.review.rating)}</p>
            <p className="mt-2 text-slate-700">{request.review.text}</p>
          </div>
        )}
      </article>
      <aside className="space-y-6">
        <div className="rounded-[2rem] bg-white p-6 shadow-sm">
          <h2 className="text-xl font-black">신청한 친구</h2>
          <div className="mt-4 space-y-3">
            {request.applications.length ? request.applications.map((application) => (
              <div key={application.id} className="flex items-center justify-between rounded-2xl bg-slate-50 p-4">
                <div><p className="font-black">{application.helper?.name || '알 수 없음'}</p><p className="text-xs text-slate-500">{formatDate(application.created_at)}</p></div>
                {isCreator && request.status === '모집 중' && <button onClick={() => run(() => api.acceptHelper(request, application.helper_id), (name) => `${name}님의 도움을 수락했어요.`)} className="rounded-full bg-sky-600 px-4 py-2 text-sm font-black text-white">수락하기</button>}
                {request.accepted_helper_id === application.helper_id && <span className="text-sm font-bold text-emerald-700">수락됨</span>}
              </div>
            )) : <p className="text-sm text-slate-500">아직 신청한 친구가 없어요.</p>}
          </div>
        </div>
        <div className="rounded-[2rem] bg-white p-6 shadow-sm">
          <h2 className="text-xl font-black">신고하기</h2>
          <p className="mt-2 text-sm text-slate-500">장난 글이나 개인정보 노출이 있다면 알려주세요.</p>
          <select value={reportReason} onChange={(event) => setReportReason(event.target.value)} className="mt-4 w-full rounded-2xl border border-slate-200 px-4 py-3">
            {['부적절한 내용', '장난 글', '개인정보 노출', '기타'].map((reason) => <option key={reason}>{reason}</option>)}
          </select>
          <button onClick={() => run(() => api.reportRequest(request, reportReason), '신고가 접수되었어요. 관리자가 확인할 예정입니다.')} className="mt-3 w-full rounded-2xl bg-rose-50 py-3 font-black text-rose-600 hover:bg-rose-100">신고 접수</button>
        </div>
      </aside>
    </section>
  )
}

function MyPage({ api }) {
  const me = api.profile
  const myRequests = api.requests.filter((request) => request.creator_id === me.id)
  const appliedRequests = api.requests.filter((request) => request.applications.some((item) => item.helper_id === me.id))
  const receivedReviews = api.requests.filter((request) => request.accepted_helper_id === me.id && request.review)
  return (
    <section className="space-y-6">
      <div className="rounded-[2rem] bg-white p-8 shadow-xl shadow-sky-100">
        <div className="flex flex-wrap items-center justify-between gap-6">
          <div><h1 className="text-3xl font-black">{me.name}님의 마이페이지</h1><p className="mt-2 text-slate-500">{me.grade}학년 {me.class_no}반 · 관심 분야: {(me.interests || []).join(', ')}</p></div>
          <div className="rounded-[2rem] bg-gradient-to-br from-sky-100 to-emerald-100 p-6 text-center"><p className="text-sm font-bold text-slate-500">도움 온도</p><p className="mt-1 text-4xl font-black text-sky-800">{getHelpTemperature(me.help_count)}℃</p><p className="mt-2 rounded-full bg-white px-4 py-2 text-sm font-black text-emerald-700">{getBadge(me.help_count)}</p></div>
        </div>
      </div>
      <div className="grid gap-6 lg:grid-cols-2">
        <Panel title="내가 올린 도움 요청">{myRequests.length ? myRequests.map((request) => <MiniRequest key={request.id} request={request} />) : <p className="text-slate-500">작성한 요청이 없어요.</p>}</Panel>
        <Panel title="내가 도와주겠다고 신청한 목록">{appliedRequests.length ? appliedRequests.map((request) => <MiniRequest key={request.id} request={request} />) : <p className="text-slate-500">신청한 도움이 없어요.</p>}</Panel>
      </div>
      <Panel title="받은 후기">{receivedReviews.length ? receivedReviews.map((request) => <div key={request.id} className="rounded-2xl bg-amber-50 p-4"><p className="font-black">{request.title}</p><p className="mt-1 text-amber-700">별점 {'⭐'.repeat(request.review.rating)}</p><p className="mt-1 text-slate-600">{request.review.text}</p></div>) : <p className="text-slate-500">아직 받은 후기가 없어요.</p>}</Panel>
    </section>
  )
}

function Notifications({ api }) {
  return (
    <section className="space-y-6">
      <div className="flex items-center justify-between"><h1 className="text-3xl font-black">알림</h1><button onClick={api.markNotificationsRead} className="rounded-full bg-slate-900 px-5 py-3 font-bold text-white">모두 읽음</button></div>
      {api.notifications.length ? <div className="space-y-3">{api.notifications.map((notice) => <div key={notice.id} className={`rounded-2xl p-5 shadow-sm ${notice.read ? 'bg-white' : 'bg-sky-50'}`}><p className="font-bold">{notice.message}</p><p className="mt-1 text-sm text-slate-500">{formatDate(notice.created_at)}</p></div>)}</div> : <EmptyState>아직 알림이 없어요.</EmptyState>}
    </section>
  )
}

function Admin({ api }) {
  const [message, setMessage] = useState('')
  async function run(action, success) {
    setMessage('')
    try { await action(); setMessage(success) } catch (err) { setMessage(err.message || '관리 작업 중 오류가 발생했어요.') }
  }
  return (
    <section className="space-y-6">
      <h1 className="text-3xl font-black">관리자 페이지</h1>
      {message && <p className="rounded-2xl bg-emerald-50 p-4 text-sm font-bold text-emerald-700">{message}</p>}
      <div className="grid gap-6 lg:grid-cols-2">
        <Panel title="전체 도움 요청 글">
          {api.requests.map((request) => <div key={request.id} className="rounded-2xl bg-slate-50 p-4"><p className="font-black">{request.hidden ? '[숨김] ' : ''}{request.title}</p><p className="mt-1 text-sm text-slate-500">{request.category} · {request.status}</p><div className="mt-3 flex gap-2"><button onClick={() => run(() => api.adminHideRequest(request.id, !request.hidden), '숨김 상태를 변경했어요.')} className="rounded-full bg-amber-100 px-3 py-2 text-sm font-bold text-amber-700">{request.hidden ? '숨김 해제' : '숨김'}</button><button onClick={() => run(() => api.adminDeleteRequest(request.id), '글을 삭제했어요.')} className="rounded-full bg-rose-100 px-3 py-2 text-sm font-bold text-rose-700">삭제</button></div></div>)}
        </Panel>
        <Panel title="신고된 글">
          {api.reports.length ? api.reports.map((report) => <div key={report.id} className="rounded-2xl bg-rose-50 p-4"><p className="font-black">{report.request?.title || '삭제된 글'}</p><p className="mt-1 text-sm text-rose-700">사유: {report.reason}</p><p className="text-sm text-slate-500">신고자: {report.reporter?.name || '알 수 없음'} · {report.status}</p><button onClick={() => run(() => api.adminResolveReport(report.id), '신고를 처리 완료로 바꿨어요.')} className="mt-3 rounded-full bg-white px-3 py-2 text-sm font-bold text-slate-700">처리 완료</button></div>) : <p className="text-slate-500">신고된 글이 없어요.</p>}
        </Panel>
      </div>
    </section>
  )
}

function RequestCard({ request }) {
  const authorName = request.anonymous ? '익명' : request.creator?.name || '알 수 없음'
  return (
    <Link to={`/requests/${request.id}`} className="group rounded-[1.7rem] bg-white p-5 shadow-sm ring-1 ring-slate-100 transition hover:-translate-y-1 hover:shadow-xl hover:shadow-sky-100">
      <div className="flex items-center justify-between gap-2"><StatusBadge status={request.status} /><UrgencyBadge urgency={request.urgency} /></div>
      <h3 className="mt-4 line-clamp-2 text-lg font-black group-hover:text-sky-700">{request.title}</h3>
      <p className="mt-3 line-clamp-2 text-sm leading-6 text-slate-500">{request.description}</p>
      <div className="mt-5 space-y-1 text-sm text-slate-500"><p>📌 {request.category}</p><p>👤 {authorName}</p><p>🕒 {formatDate(request.created_at)}</p></div>
    </Link>
  )
}

function StatusBadge({ status }) {
  const styles = { '모집 중': 'bg-emerald-100 text-emerald-700', '진행 중': 'bg-blue-100 text-blue-700', 완료: 'bg-slate-100 text-slate-600' }
  return <span className={`rounded-full px-3 py-1 text-xs font-bold ${styles[status] || styles['모집 중']}`}>{status}</span>
}

function UrgencyBadge({ urgency }) {
  const styles = { 낮음: 'bg-slate-100 text-slate-600', 보통: 'bg-amber-100 text-amber-700', 높음: 'bg-rose-100 text-rose-700' }
  return <span className={`rounded-full px-3 py-1 text-xs font-bold ${styles[urgency] || styles.보통}`}>{urgency}</span>
}

function AuthCard({ title, subtitle, children }) {
  return <div className="mx-auto max-w-lg rounded-[2rem] bg-white p-8 shadow-xl shadow-sky-100"><h1 className="text-3xl font-black">{title}</h1><p className="mt-2 text-sm text-slate-500">{subtitle}</p><div className="mt-6">{children}</div></div>
}

function Input({ label, value, onChange, type = 'text', placeholder = '' }) {
  return <label className="block"><span className="mb-2 block text-sm font-bold text-slate-600">{label}</span><input type={type} value={value} placeholder={placeholder} onChange={(event) => onChange(event.target.value)} className="w-full rounded-2xl border border-slate-200 bg-white px-4 py-3 outline-none transition focus:border-sky-400 focus:ring-4 focus:ring-sky-100" /></label>
}

function Select({ label, value, onChange, options }) {
  return <label className="block"><span className="mb-2 block text-sm font-bold text-slate-600">{label}</span><select value={value} onChange={(event) => onChange(event.target.value)} className="w-full rounded-2xl border border-slate-200 bg-white px-4 py-3 outline-none transition focus:border-sky-400 focus:ring-4 focus:ring-sky-100">{options.map((option) => <option key={option} value={option}>{option}</option>)}</select></label>
}

function EmptyState({ children }) {
  return <div className="rounded-3xl border border-dashed border-slate-300 bg-white p-10 text-center text-slate-500 shadow-sm">{children || '아직 도움 요청이 없어요. 첫 번째 도움 요청을 작성해보세요!'}</div>
}

function ErrorBox({ children }) {
  return <p className="rounded-2xl bg-rose-50 p-3 text-sm font-bold text-rose-600">{children}</p>
}

function Panel({ title, children }) {
  return <section className="rounded-[2rem] bg-white p-6 shadow-sm"><h2 className="mb-4 text-xl font-black">{title}</h2><div className="space-y-3">{children}</div></section>
}

function MiniRequest({ request }) {
  return <Link to={`/requests/${request.id}`} className="flex items-center justify-between rounded-2xl bg-slate-50 p-4 hover:bg-sky-50"><div><p className="font-black">{request.title}</p><p className="mt-1 text-sm text-slate-500">{request.category} · {formatDate(request.created_at)}</p></div><StatusBadge status={request.status} /></Link>
}

export default function App() {
  return (
    <BrowserRouter>
      <AppShell />
    </BrowserRouter>
  )
}
