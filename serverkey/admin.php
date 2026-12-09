<?php
/**
 * PHUCVN IPA DEV - Admin Control Panel
 * Quản lý 5 loại key bản quyền: 1 giờ, 1 ngày, 7 ngày, 30 ngày, vĩnh viễn
 */
require_once __DIR__ . '/config.php';
require_once __DIR__ . '/lib/CoreEngine.php';

if (PHP_SAPI !== 'cli' && !headers_sent()) {
    header('Cache-Control: no-store, no-cache, must-revalidate, max-age=0');
    header('Pragma: no-cache');
    header('X-Content-Type-Options: nosniff');
    header('X-Frame-Options: DENY');
    header('Referrer-Policy: no-referrer');
}

$settings = getSettings();
$msg = $_SESSION['flash_msg'] ?? '';
$error = $_SESSION['flash_error'] ?? '';
$newlyCreatedKeys = $_SESSION['newly_created_keys'] ?? [];
$newlyCreatedMeta = $_SESSION['newly_created_meta'] ?? null;
unset($_SESSION['flash_msg'], $_SESSION['flash_error'], $_SESSION['newly_created_keys'], $_SESSION['newly_created_meta']);

function csrfField(): string {
    return '<input type="hidden" name="csrf_token" value="' . htmlspecialchars(getCsrfToken(), ENT_QUOTES, 'UTF-8') . '">';
}

function checkAdminLoginRateLimit(string $ip, bool $recordFailure = false): bool {
    return withLockedJson(LOGIN_LIMITS_FILE, [], function (&$map, &$dirty) use ($ip, $recordFailure) {
        $now = time();
        foreach ($map as $k => $v) {
            if (($v['blocked_until'] ?? 0) <= $now && ($v['window_start'] ?? 0) + 600 <= $now) {
                unset($map[$k]);
                $dirty = true;
            }
        }
        $entry = $map[$ip] ?? ['window_start' => $now, 'count' => 0, 'blocked_until' => 0];
        if (($entry['blocked_until'] ?? 0) > $now) {
            return false;
        }
        if ($recordFailure) {
            if (($now - ($entry['window_start'] ?? 0)) >= 600) {
                $entry['window_start'] = $now;
                $entry['count'] = 1;
            } else {
                $entry['count'] = intval($entry['count']) + 1;
                if ($entry['count'] >= 6) {
                    $entry['blocked_until'] = $now + 900;
                }
            }
            $map[$ip] = $entry;
            $dirty = true;
        }
        return true;
    });
}

$clientDevInfo = resolveClientDeviceIdentity(isset($_POST['device_fp']) ? (string)$_POST['device_fp'] : null, true);

// Đăng xuất
if (isset($_GET['action']) && $_GET['action'] === 'logout') {
    logoutAdminSession(
        (string)($_SESSION['admin_current_user'] ?? ''),
        !empty($_SESSION['admin_is_master']),
        (string)($_SESSION['admin_session_token'] ?? '')
    );
    $_SESSION = [];
    if (ini_get('session.use_cookies')) {
        $p = session_get_cookie_params();
        setcookie(session_name(), '', time() - 42000, $p['path'], $p['domain'], $p['secure'], $p['httponly']);
    }
    @session_destroy();
    header('Location: admin.php');
    exit;
}

// Đăng nhập Admin (CSRF + Rate-limit + Argon2/Bcrypt Hash + 1 Tài khoản = 1 Thiết bị HWID)
if ($_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action']) && $_POST['action'] === 'admin_login') {
    $clientIp = $_SERVER['REMOTE_ADDR'] ?? 'unknown';
    $adminUser = trim($_POST['username'] ?? '');
    $adminPass = trim($_POST['password'] ?? '');

    if (!verifyCsrfToken($_POST['csrf_token'] ?? '')) {
        $error = 'Phiên bảo mật CSRF không hợp lệ. Vui lòng tải lại trang!';
    } elseif (!checkAdminLoginRateLimit($clientIp, false)) {
        $error = 'Quá nhiều lần đăng nhập sai. Vui lòng thử lại sau 15 phút!';
    } else {
        $authRes = authenticateAndBindAdminAccount($adminUser, $adminPass, $settings, $clientDevInfo, $clientIp);
        if (!empty($authRes['ok'])) {
            @session_regenerate_id(true);
            $_SESSION['admin_logged_in'] = true;
            $_SESSION['admin_current_user'] = $authRes['username'];
            $_SESSION['admin_is_master'] = !empty($authRes['is_master']);
            $_SESSION['admin_session_token'] = $authRes['session_token'];
            $_SESSION['admin_device_hwid'] = $authRes['hwid'];
            $_SESSION['admin_device_fp_hash'] = $authRes['fp_hash'];
            $_SESSION['admin_ua_hash'] = $authRes['ua_hash'];
            $_SESSION['csrf_token'] = bin2hex(random_bytes(32));
            $bindNote = !empty($authRes['bound_now'])
                ? " (Gắn thiết bị đầu tiên HWID: {$authRes['hwid']} • {$authRes['device_label']})"
                : " (HWID: {$authRes['hwid']})";
            addLog('login_success', $authRes['username'], 'Đăng nhập trang quản trị Server Key thành công' . $bindNote, $clientIp, $authRes['hwid']);
            header('Location: admin.php');
            exit;
        }
        checkAdminLoginRateLimit($clientIp, true);
        $failCode = (string)($authRes['code'] ?? '');
        $logType = in_array($failCode, ['HWID_MISMATCH', 'DEVICE_BANNED', 'HWID_BLOCKED'], true) ? 'ACCOUNT_HWID_DENY' : 'login_fail';
        addLog($logType, $adminUser, (string)($authRes['error'] ?? 'Đăng nhập admin thất bại'), $clientIp, $clientDevInfo['hwid']);
        $error = $authRes['error'] ?: 'Sai tài khoản hoặc mật khẩu quản trị!';
    }
}

$isLoggedIn = !empty($_SESSION['admin_logged_in']);
if ($isLoggedIn) {
    $sessCheck = verifyCurrentAdminSession($settings, $clientDevInfo);
    if (empty($sessCheck['valid'])) {
        $_SESSION = [];
        if (ini_get('session.use_cookies')) {
            $p = session_get_cookie_params();
            setcookie(session_name(), '', time() - 42000, $p['path'], $p['domain'], $p['secure'], $p['httponly']);
        }
        @session_destroy();
        $isLoggedIn = false;
        if (!empty($sessCheck['reason'])) {
            $error = $sessCheck['reason'];
        }
    }
}

// Xử lý các thao tác quản trị khi đã đăng nhập (Bắt buộc CSRF Token)
if ($isLoggedIn && $_SERVER['REQUEST_METHOD'] === 'POST' && isset($_POST['action'])) {
    $act = $_POST['action'];
    $actor = $_SESSION['admin_current_user'] ?? 'admin';
    if (!verifyCsrfToken($_POST['csrf_token'] ?? '')) {
        $_SESSION['flash_error'] = 'Lỗi xác thực CSRF Token! Vui lòng thao tác lại.';
        header('Location: admin.php');
        exit;
    }

    // 1. Thêm tài khoản thủ công (5 loại thời hạn: 1h, 1d, 7d, 30d, permanent)
    if ($act === 'add_user') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        $uPass = trim($_POST['password'] ?? '');
        $uRole = trim($_POST['role'] ?? 'member');
        $uHwid = trim($_POST['hwid'] ?? '');
        $uDuration = trim($_POST['duration'] ?? '30d');

        if (empty($uName) || empty($uPass)) {
            $error = 'Vui lòng nhập đầy đủ tên tài khoản và mật khẩu!';
        } elseif (findUserByUsername($uName)) {
            $error = 'Tài khoản "' . htmlspecialchars($uName) . '" đã tồn tại!';
        } else {
            $expiry = calculateExpiryDate($uDuration);

            upsertUser([
                'id' => time() . random_int(100, 999),
                'username' => $uName,
                'password' => hashUserPassword($uPass),
                'role' => $uRole,
                'hwid' => $uHwid,
                'device_fp_hash' => '',
                'device_label' => '',
                'active_session_token' => '',
                'active_ua_hash' => '',
                'is_active' => true,
                'expiry_date' => $expiry,
                'created_at' => date('Y-m-d H:i:s'),
                'api_key' => '',
                'last_login' => null,
                'last_ip' => '',
                'is_hwid_blocked' => false
            ]);
            $durLabel = formatDurationLabel($uDuration);
            addLog('admin', $actor, "Thêm tài khoản mới: {$uName} ({$uRole}, Hạn: {$durLabel})");
            $msg = "Đã thêm thành công tài khoản: {$uName} (Hạn: {$durLabel})";
        }
    }

    // 2. Xóa tài khoản
    elseif ($act === 'delete_user') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        withLockedJson(USERS_FILE, [], function (&$users, &$dirty) use ($uName) {
            $newUsers = [];
            foreach ($users as $u) {
                if (strtolower(trim((string)($u['username'] ?? ''))) !== $uName) {
                    $newUsers[] = $u;
                } else {
                    $dirty = true;
                }
            }
            $users = $newUsers;
            return true;
        });
        addLog('admin', $actor, "Đã xóa tài khoản: {$uName}");
        $msg = "Đã xóa tài khoản: {$uName}";
    }

    // 3. Khóa / Mở khóa tài khoản
    elseif ($act === 'toggle_status') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        $toggled = withLockedJson(USERS_FILE, [], function (&$users, &$dirty) use ($uName) {
            foreach ($users as $i => $u) {
                if (strtolower(trim((string)($u['username'] ?? ''))) === $uName) {
                    $users[$i]['is_active'] = empty($u['is_active']);
                    if (empty($users[$i]['is_active'])) {
                        $users[$i]['active_session_token'] = '';
                    }
                    $dirty = true;
                    return $users[$i]['is_active'] ? 'Kích hoạt' : 'Khóa';
                }
            }
            return null;
        });
        if ($toggled !== null) {
            addLog('admin', $actor, "Thay đổi trạng thái tài khoản {$uName}: {$toggled}");
            $msg = "Đã {$toggled} tài khoản: {$uName}";
        }
    }

    // 4. Đặt lại HWID (mở slot liên kết 1 thiết bị mới & đăng xuất thiết bị cũ ngay lập tức)
    elseif ($act === 'reset_hwid') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        $found = withLockedJson(USERS_FILE, [], function (&$users, &$dirty) use ($uName) {
            foreach ($users as $i => $u) {
                if (strtolower(trim((string)($u['username'] ?? ''))) === $uName) {
                    $users[$i]['hwid'] = '';
                    $users[$i]['device_fp_hash'] = '';
                    $users[$i]['device_label'] = '';
                    $users[$i]['active_session_token'] = '';
                    $users[$i]['active_ua_hash'] = '';
                    $dirty = true;
                    return true;
                }
            }
            return false;
        });
        if ($found) {
            addLog('admin', $actor, "Reset HWID tài khoản: {$uName}");
            $msg = "Đã reset HWID & thu hồi phiên của tài khoản: {$uName}. Thiết bị mới sẽ tự động liên kết ở lần đăng nhập tiếp theo.";
        }
    }

    // 4b. Đuổi phiên đăng nhập (Kick session nhưng vẫn giữ HWID máy đã gắn)
    elseif ($act === 'kick_user_session') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        $kicked = withLockedJson(USERS_FILE, [], function (&$users, &$dirty) use ($uName) {
            foreach ($users as $i => $u) {
                if (strtolower(trim((string)($u['username'] ?? ''))) === $uName) {
                    $users[$i]['active_session_token'] = '';
                    $dirty = true;
                    return true;
                }
            }
            return false;
        });
        if ($kicked) {
            addLog('admin', $actor, "Kick phiên đăng nhập tài khoản: {$uName}");
            $msg = "Đã đăng xuất bắt buộc tài khoản {$uName} (vẫn giữ liên kết HWID thiết bị hiện tại).";
        }
    }

    // 5. Gia hạn thời gian sử dụng
    elseif ($act === 'extend_user') {
        $uName = strtolower(trim($_POST['username'] ?? ''));
        $addDuration = trim($_POST['add_duration'] ?? '30d');
        $updated = withLockedJson(USERS_FILE, [], function (&$users, &$dirty) use ($uName, $addDuration) {
            foreach ($users as $i => $u) {
                if (strtolower(trim((string)($u['username'] ?? ''))) === $uName) {
                    $currentExp = $users[$i]['expiry_date'] ?? 'permanent';
                    $users[$i]['expiry_date'] = calculateExpiryDate($addDuration, $currentExp);
                    $dirty = true;
                    return true;
                }
            }
            return false;
        });
        if ($updated) {
            $label = formatDurationLabel($addDuration);
            addLog('admin', $actor, "Gia hạn tài khoản {$uName}: {$label}");
            $msg = "Đã gia hạn tài khoản {$uName}: {$label}";
        }
    }

    // 6. Tạo 5 loại mã Key bản quyền: 1h, 1d, 7d, 30d, permanent
    elseif ($act === 'create_key') {
        $duration = trim($_POST['key_duration'] ?? '30d');
        $role = strtolower(trim((string)($_POST['key_role'] ?? 'vip')));
        if (!in_array($role, ['vip', 'member'], true)) {
            $role = 'vip';
        }
        $qty = max(1, min(50, intval($_POST['quantity'] ?? 1)));
        $maxDevices = isset($_POST['max_devices']) ? intval($_POST['max_devices']) : 1;

        // Định dạng prefix theo thời hạn
        $prefix = 'VIP-';
        if ($duration === '1h') $prefix = '1H-';
        elseif ($duration === '1d') $prefix = '1D-';
        elseif ($duration === '7d') $prefix = '7D-';
        elseif ($duration === '30d') $prefix = '30D-';
        elseif ($duration === 'permanent') $prefix = 'LIFE-';

        $keys = getKeys();
        $createdKeys = [];
        for ($k = 0; $k < $qty; $k++) {
            $keyCode = 'BENAPPVIP-' . $prefix . strtoupper(substr(bin2hex(random_bytes(3)), 0, 4) . '-' . substr(bin2hex(random_bytes(3)), 0, 4));
            $keys[] = [
                'key' => $keyCode,
                'duration' => $duration, // 1h, 1d, 7d, 30d, permanent
                'role' => $role,
                'status' => 'active',
                'max_devices' => $maxDevices,
                'devices' => [],
                'expiry_date' => null,
                'expiry_ts' => 0,
                'bonus_seconds' => 0,
                'is_used' => false,
                'used_by' => null,
                'used_at' => null,
                'created_at' => date('Y-m-d H:i:s')
            ];
            $createdKeys[] = $keyCode;
        }
        saveKeys($keys);
        $durName = formatDurationLabel($duration);
        $devName = ($maxDevices === 0) ? 'Không giới hạn thiết bị' : "{$maxDevices} thiết bị";
        $roleLabel = strtoupper($role);
        addLog('admin', $actor, "Tạo {$qty} Key bản quyền mới loại {$durName} (Giới hạn: {$devName})");
        $msg = "Đã tạo thành công {$qty} Key bản quyền loại {$durName} (Giới hạn: {$devName})!";
        $_SESSION['newly_created_keys'] = $createdKeys;
        $_SESSION['newly_created_meta'] = [
            'duration' => $durName,
            'devices' => $devName,
            'qty' => $qty,
            'role' => $roleLabel
        ];
    }

    // 7. Xóa Key bản quyền
    elseif ($act === 'delete_key') {
        $keyCode = strtoupper(trim($_POST['key'] ?? ''));
        $keys = getKeys();
        $newKeys = [];
        foreach ($keys as $k) {
            if (strtoupper($k['key']) !== $keyCode) {
                $newKeys[] = $k;
            }
        }
        saveKeys($newKeys);
        $msg = "Đã xóa Key: {$keyCode}";
    }

    // 7a. Khóa / Mở khóa Key
    elseif ($act === 'toggle_key_status') {
        $keyCode = strtoupper(trim($_POST['key'] ?? ''));
        $keys = getKeys();
        foreach ($keys as &$k) {
            if (strtoupper($k['key']) === $keyCode) {
                $cur = strtolower((string)($k['status'] ?? 'active'));
                $next = ($cur === 'revoked' || $cur === 'banned') ? 'active' : 'revoked';
                $k['status'] = $next;
                addLog('admin', $actor, "Đổi trạng thái Key {$keyCode} -> {$next}");
                $msg = "Đã chuyển trạng thái Key {$keyCode} sang: " . ($next === 'active' ? 'HOẠT ĐỘNG' : 'ĐÃ KHÓA');
                break;
            }
        }
        unset($k);
        saveKeys($keys);
    }

    // 7b. Reset toàn bộ Key (xóa thiết bị, làm mới thời hạn, cho phép đổi máy)
    elseif ($act === 'reset_key' || $act === 'reset_key_hwid') {
        $keyCode = strtoupper(trim($_POST['key'] ?? ''));
        $keys = getKeys();
        foreach ($keys as &$k) {
            if (strtoupper($k['key']) === $keyCode) {
                $k['devices'] = [];
                $k['used_by'] = null;
                $k['is_used'] = false;
                $k['used_at'] = null;
                $k['activated_at'] = null;
                $k['expiry_date'] = null;
                $k['expiry_ts'] = 0;
                $k['expires_at'] = null;
                $k['bonus_seconds'] = 0;
                $k['status'] = 'active';
                $k['is_banned'] = false;
                addLog('admin', $actor, "Reset toàn bộ Key {$keyCode} về trạng thái ban đầu");
                $msg = "Đã Reset thành công Key: {$keyCode}! Key đã trở về trạng thái mới (chưa sử dụng, xóa toàn bộ thiết bị).";
                break;
            }
        }
        unset($k);
        saveKeys($keys);
    }

    // 7b2. Reset toàn bộ thiết bị của TẤT CẢ các Key
    elseif ($act === 'reset_all_keys') {
        $keys = getKeys();
        $count = 0;
        foreach ($keys as &$k) {
            if (!empty($k['devices']) || !empty($k['is_used'])) {
                $k['devices'] = [];
                $k['used_by'] = null;
                $k['is_used'] = false;
                $count++;
            }
        }
        unset($k);
        saveKeys($keys);
        addLog('admin', 'admin', "Reset toàn bộ thiết bị của {$count} key");
        $msg = "Đã Reset thiết bị cho toàn bộ {$count} Key thành công! Khách hàng có thể đổi máy tự do.";
    }

    // 7c. Xóa 1 thiết bị cụ thể khỏi Key (Kick thiết bị để nhường chỗ)
    elseif ($act === 'remove_key_device') {
        $keyCode = strtoupper(trim($_POST['key'] ?? ''));
        $hwidToRemove = trim($_POST['hwid'] ?? '');
        $keys = getKeys();
        foreach ($keys as &$k) {
            if (strtoupper($k['key']) === $keyCode) {
                $newDevs = [];
                $devList = $k['devices'] ?? [];
                foreach ($devList as $dev) {
                    if (strcasecmp(trim($dev['hwid']), $hwidToRemove) !== 0) {
                        $newDevs[] = $dev;
                    }
                }
                $k['devices'] = $newDevs;
                $k['used_by'] = !empty($newDevs) ? implode(', ', array_column($newDevs, 'hwid')) : null;
                if (empty($newDevs)) {
                    $k['is_used'] = false;
                }
                addLog('admin', 'admin', "Đã gỡ thiết bị {$hwidToRemove} khỏi Key {$keyCode}");
                $msg = "Đã gỡ thiết bị ({$hwidToRemove}) khỏi Key: {$keyCode} thành công!";
                break;
            }
        }
        unset($k);
        saveKeys($keys);
    }

    // 7d. Cập nhật số thiết bị tối đa cho Key đã có
    elseif ($act === 'update_key_max_devices') {
        $keyCode = strtoupper(trim($_POST['key'] ?? ''));
        $newMax = max(0, intval($_POST['max_devices'] ?? 1));
        $keys = getKeys();
        foreach ($keys as &$k) {
            if (strtoupper($k['key']) === $keyCode) {
                $k['max_devices'] = $newMax;
                $devName = ($newMax === 0) ? 'Không giới hạn thiết bị' : "{$newMax} thiết bị";
                addLog('admin', 'admin', "Cập nhật giới hạn thiết bị Key {$keyCode} -> {$devName}");
                $msg = "Đã cập nhật giới hạn thiết bị cho Key {$keyCode} thành: {$devName}!";
                break;
            }
        }
        unset($k);
        saveKeys($keys);
    }

    // 7e. Cộng giờ cho Key lẻ (hỗ trợ key đang chạy, key chưa kích hoạt -> dự phòng, key hết hạn -> gia hạn từ bây giờ)
    elseif ($act === 'extend_key_hours' || $act === 'extend_all_active_keys') {
        $rawHours = str_replace(',', '.', trim((string)($_POST['add_hours'] ?? '0')));
        $hoursVal = is_numeric($rawHours) ? floatval($rawHours) : 0.0;
        $addSecs = (int)round($hoursVal * 3600);

        if ($hoursVal <= 0 || $hoursVal > 8760 || $addSecs < 60) {
            $error = 'Số giờ cộng thêm không hợp lệ (tối thiểu 0.1 giờ, tối đa 8760 giờ).';
        } elseif ($act === 'extend_key_hours') {
            $keyCode = strtoupper(trim((string)($_POST['key'] ?? '')));
            if ($keyCode === '') {
                $error = 'Vui lòng nhập hoặc chọn mã Key cần cộng giờ!';
            } else {
                $now = time();
                $res = withLockedJson(KEYS_FILE, [], function (&$keys, &$dirty) use ($keyCode, $addSecs, $now) {
                    foreach ($keys as &$k) {
                        if (strcasecmp(trim((string)($k['key'] ?? '')), $keyCode) === 0) {
                            $status = applyHoursToKeyRecord($k, $addSecs, $now, true, true);
                            if (in_array($status, ['extended_active', 'revived_expired', 'added_unused_bonus'], true)) {
                                $dirty = true;
                            }
                            return ['found' => true, 'status' => $status, 'record' => $k];
                        }
                    }
                    unset($k);
                    return ['found' => false, 'status' => 'not_found', 'record' => null];
                });

                $addedText = formatSecondsText($addSecs);
                if (empty($res['found'])) {
                    $error = "Không tìm thấy mã Key: {$keyCode}";
                } else {
                    $rec = $res['record'];
                    $realKey = (string)($rec['key'] ?? $keyCode);
                    switch ($res['status']) {
                        case 'extended_active':
                            addLog('EXTEND_KEY_HOURS', $actor, "Cộng +{$addedText} cho key đang chạy {$realKey} -> {$rec['expiry_date']}");
                            $msg = "Đã cộng +{$addedText} cho Key {$realKey} (Hạn mới: {$rec['expiry_date']}).";
                            break;
                        case 'revived_expired':
                            addLog('EXTEND_KEY_HOURS', $actor, "Gia hạn key hết hạn {$realKey} +{$addedText} -> {$rec['expiry_date']}");
                            $msg = "Key {$realKey} đã hết hạn trước đó — đã cộng +{$addedText} tính từ hiện tại (Hạn mới: {$rec['expiry_date']}).";
                            break;
                        case 'added_unused_bonus':
                            $bonusTotal = formatSecondsText(intval($rec['bonus_seconds'] ?? $addSecs));
                            addLog('EXTEND_KEY_HOURS', $actor, "Cộng +{$addedText} dự phòng cho key chưa dùng {$realKey} (tổng dự phòng: {$bonusTotal})");
                            $msg = "Key {$realKey} chưa kích hoạt — đã cộng +{$addedText} giờ dự phòng (Tổng dự phòng: {$bonusTotal}). Giờ sẽ tự động cộng khi kích hoạt lần đầu.";
                            break;
                        case 'skipped_permanent':
                            $error = "Key {$realKey} là gói Vĩnh Viễn nên không cần cộng giờ.";
                            break;
                        case 'skipped_revoked':
                            $error = "Key {$realKey} đang bị khóa/thu hồi! Hãy mở khóa Key trước khi cộng giờ.";
                            break;
                        default:
                            $error = "Không thể cộng giờ cho Key {$realKey}.";
                            break;
                    }
                }
            }
        } else {
            // 7f. Cộng giờ hàng loạt cho TẤT CẢ Key đang hoạt động
            $includeUnused = !empty($_POST['include_unused']);
            $now = time();
            $stats = withLockedJson(KEYS_FILE, [], function (&$keys, &$dirty) use ($addSecs, $now, $includeUnused) {
                $counts = [
                    'extended_active' => 0,
                    'added_unused_bonus' => 0,
                    'skipped_permanent' => 0,
                    'skipped_expired' => 0,
                    'skipped_revoked' => 0,
                    'skipped_unused' => 0,
                ];
                foreach ($keys as &$k) {
                    $st = applyHoursToKeyRecord($k, $addSecs, $now, $includeUnused, false);
                    if (isset($counts[$st])) {
                        $counts[$st]++;
                    }
                }
                unset($k);
                if ($counts['extended_active'] > 0 || $counts['added_unused_bonus'] > 0) {
                    $dirty = true;
                }
                return $counts;
            });

            $addedText = formatSecondsText($addSecs);
            $updatedTotal = $stats['extended_active'] + $stats['added_unused_bonus'];
            if ($updatedTotal > 0) {
                $parts = ["{$stats['extended_active']} key đang hoạt động"];
                if ($includeUnused) {
                    $parts[] = "{$stats['added_unused_bonus']} key chưa kích hoạt (+giờ dự phòng)";
                }
                $skipParts = [];
                if (!$includeUnused && $stats['skipped_unused'] > 0) $skipParts[] = "{$stats['skipped_unused']} chưa dùng";
                if ($stats['skipped_expired'] > 0) $skipParts[] = "{$stats['skipped_expired']} hết hạn";
                if ($stats['skipped_permanent'] > 0) $skipParts[] = "{$stats['skipped_permanent']} vĩnh viễn";
                if ($stats['skipped_revoked'] > 0) $skipParts[] = "{$stats['skipped_revoked']} đã khóa";
                $skipNote = !empty($skipParts) ? ' (Bỏ qua: ' . implode(', ', $skipParts) . ')' : '';

                addLog('EXTEND_ALL_KEYS', $actor, "Cộng +{$addedText} cho " . implode(' + ', $parts) . $skipNote);
                $msg = "Đã cộng +{$addedText} cho " . implode(' và ', $parts) . " thành công!{$skipNote}";
            } else {
                $error = "Không có Key đang hoạt động nào phù hợp để cộng +{$addedText} (Bỏ qua: {$stats['skipped_unused']} chưa dùng, {$stats['skipped_expired']} hết hạn, {$stats['skipped_permanent']} vĩnh viễn, {$stats['skipped_revoked']} đã khóa).";
            }
        }
    }

    // 8. Cập nhật Cài đặt hệ thống
    elseif ($act === 'update_settings') {
        $settings['app_name'] = trim($_POST['app_name'] ?? 'BEN APP VIP');
        $settings['admin_user'] = trim($_POST['admin_user'] ?? 'phucvn_admin');
        if (!empty($_POST['admin_pass'])) {
            $settings['admin_pass_hash'] = hashUserPassword(trim($_POST['admin_pass']));
        }
        $settings['allow_register'] = !empty($_POST['allow_register']);
        $settings['require_key'] = !empty($_POST['require_key']);
        $settings['auto_activate'] = !empty($_POST['auto_activate']);
        $settings['default_duration'] = trim($_POST['default_duration'] ?? '30d');
        $settings['bind_hwid'] = !empty($_POST['bind_hwid']);
        $settings['lock_master_hwid'] = !empty($_POST['lock_master_hwid']);
        $settings['telegram_support'] = trim($_POST['telegram_support'] ?? '');

        saveSettings($settings);
        addLog('admin', $actor, "Cập nhật cấu hình hệ thống");
        $msg = "Đã lưu cài đặt hệ thống thành công!";
    }

    elseif ($act === 'reset_master_hwid') {
        withLockedJson(MASTER_SESSION_FILE, [], function (&$master, &$dirty) {
            $master['hwid'] = '';
            $master['device_fp_hash'] = '';
            $master['device_label'] = '';
            $dirty = true;
            return true;
        });
        addLog('admin', $actor, "Reset liên kết HWID cho tài khoản Master Admin");
        $msg = "Đã xóa liên kết HWID của Master Admin. Máy tiếp theo đăng nhập sẽ trở thành thiết bị chính thức.";
    }

    // 9. Công tắc Đóng/Mở Server & Ép Cập Nhật (Toàn hệ thống)
    elseif ($act === 'update_security_policy') {
        $isOpen = !empty($_POST['server_open']);
        $settings['server_open'] = $isOpen;
        $settings['system_paused'] = !$isOpen;
        $settings['server_closed_message'] = trim($_POST['server_closed_message'] ?? '');
        $settings['force_update'] = !empty($_POST['force_update']);
        $settings['min_required_version'] = trim($_POST['min_required_version'] ?? '2.1.0');
        $settings['latest_version'] = trim($_POST['latest_version'] ?? '2.1.0');
        $settings['download_url'] = trim($_POST['download_url'] ?? '');
        $settings['update_message'] = trim($_POST['update_message'] ?? '');
        $settings['enforce_binary_hash'] = !empty($_POST['enforce_binary_hash']);
        saveSettings($settings);
        addLog('SECURITY_POLICY', $actor, 'Cập nhật Kill-Switch (' . ($isOpen ? 'OPEN' : 'CLOSED') . '), min_ver=' . $settings['min_required_version']);
        $msg = $isOpen ? 'Đã MỞ Server & lưu chính sách cập nhật thành công!' : 'CẢNH BÁO: Đã ĐÓNG Server toàn hệ thống! App sẽ khóa mọi truy cập ngay lập tức.';
    }

    // 10. Cấu hình Kill-Switch / Force Update theo từng Gói App (Bundle ID)
    elseif ($act === 'upsert_package_policy') {
        $pkgId = trim($_POST['package_id'] ?? '');
        if ($pkgId !== '') {
            if (!isset($settings['packages']) || !is_array($settings['packages'])) {
                $settings['packages'] = [];
            }
            $settings['packages'][$pkgId] = [
                'server_open' => !empty($_POST['pkg_server_open']),
                'server_closed_message' => trim($_POST['pkg_closed_message'] ?? ''),
                'force_update' => !empty($_POST['pkg_force_update']),
                'min_required_version' => trim($_POST['pkg_min_version'] ?? ''),
                'latest_version' => trim($_POST['pkg_latest_version'] ?? ''),
                'download_url' => trim($_POST['pkg_download_url'] ?? ''),
                'update_message' => trim($_POST['pkg_update_message'] ?? ''),
                'enforce_binary_hash' => !empty($_POST['pkg_enforce_hash']),
            ];
            saveSettings($settings);
            addLog('PKG_POLICY', $actor, "Cập nhật chính sách gói {$pkgId}");
            $msg = "Đã cập nhật chính sách cho gói {$pkgId}!";
        }
    }

    elseif ($act === 'delete_package_policy') {
        $pkgId = trim($_POST['package_id'] ?? '');
        if (isset($settings['packages'][$pkgId])) {
            unset($settings['packages'][$pkgId]);
            saveSettings($settings);
            $msg = "Đã xóa cấu hình riêng của gói {$pkgId}.";
        }
    }

    // 10c. Quản lý & Upload File Mod Online (.3105 OTA)
    elseif ($act === 'upload_remote_patch') {
        $fileInfo = $_FILES['patch_file'] ?? null;
        $replaceId = trim((string)($_POST['replace_id'] ?? ''));
        $displayName = trim((string)($_POST['display_name'] ?? ''));
        $gameCategory = strtolower(trim((string)($_POST['game_category'] ?? 'ffvn')));
        if (!in_array($gameCategory, ['ffvn', 'ffth', 'ffmax'], true)) $gameCategory = 'ffvn';
        $category = strtolower(trim((string)($_POST['category'] ?? 'aim')));
        if (!in_array($category, ['aim', 'esp', 'modskin'], true)) $category = 'aim';
        $author = trim((string)($_POST['author'] ?? 'BEN APP VIP'));
        if ($author === '') $author = 'BEN APP VIP';
        $autoApply = !empty($_POST['auto_apply']);
        $enabled = !empty($_POST['enabled']);

        if (!$fileInfo || ($fileInfo['error'] ?? UPLOAD_ERR_NO_FILE) !== UPLOAD_ERR_OK || !is_uploaded_file($fileInfo['tmp_name'])) {
            $error = 'Vui lòng chọn file .3105 hợp lệ để upload.';
        } else {
            $origName = basename((string)($fileInfo['name'] ?? 'patch.3105'));
            $size = intval($fileInfo['size'] ?? 0);
            $fh = @fopen($fileInfo['tmp_name'], 'rb');
            $magic = $fh ? fread($fh, 10) : '';
            if ($fh) fclose($fh);
            if (strtolower(pathinfo($origName, PATHINFO_EXTENSION)) !== '3105' || $size <= 10 || $size > 64 * 1024 * 1024 || $magic !== "3105PATCH\0") {
                $error = 'File không phải định dạng gói .3105 hợp lệ (hoặc vượt 64MB).';
            } elseif (!ensureRemotePatchesDir()) {
                $error = 'Không thể tạo thư mục lưu trữ file .3105 trên server.';
            } else {
                $sha256 = hash_file('sha256', $fileInfo['tmp_name']);
                $patches = getRemotePatches();
                $targetIdx = null;
                if ($replaceId !== '') {
                    foreach ($patches as $idx => $existing) {
                        if ((string)($existing['id'] ?? '') === $replaceId) {
                            $targetIdx = $idx;
                            break;
                        }
                    }
                }
                $patchId = $targetIdx !== null ? (string)$patches[$targetIdx]['id'] : bin2hex(random_bytes(8));
                $storageName = $patchId . '.3105';
                $destPath = remotePatchStoragePath($storageName);
                if ($destPath === null || !@move_uploaded_file($fileInfo['tmp_name'], $destPath)) {
                    $error = 'Không thể lưu file .3105 lên server.';
                } else {
                    if ($displayName === '') {
                        $displayName = pathinfo($origName, PATHINFO_FILENAME);
                    }
                    $version = $targetIdx !== null ? (intval($patches[$targetIdx]['version'] ?? 1) + 1) : 1;
                    $record = [
                        'id' => $patchId,
                        'file_name' => $origName,
                        'display_name' => $displayName,
                        'game_category' => $gameCategory,
                        'category' => $category,
                        'author' => $author,
                        'version' => $version,
                        'sha256' => $sha256,
                        'size' => $size,
                        'storage_name' => $storageName,
                        'enabled' => $enabled,
                        'auto_apply' => $autoApply,
                        'updated_at' => date('Y-m-d H:i:s'),
                    ];
                    if ($targetIdx !== null) {
                        $patches[$targetIdx] = $record;
                        $msg = "Đã cập nhật file {$displayName} (v{$version}) — app sẽ tự tải và áp dụng bản mới.";
                    } else {
                        array_unshift($patches, $record);
                        $msg = "Đã thêm file {$displayName} (v1) lên ServerKey — app sẽ tự tải về.";
                    }
                    saveRemotePatches($patches);
                    addLog('REMOTE_PATCH_UPLOAD', $actor, "{$displayName} ({$origName}) v{$version} auto=" . ($autoApply ? '1' : '0'));
                }
            }
        }
    }

    elseif ($act === 'toggle_remote_patch') {
        $patchId = trim((string)($_POST['patch_id'] ?? ''));
        $patches = getRemotePatches();
        foreach ($patches as &$rp) {
            if ((string)($rp['id'] ?? '') === $patchId) {
                $rp['enabled'] = empty($rp['enabled']);
                $rp['updated_at'] = date('Y-m-d H:i:s');
                $msg = !empty($rp['enabled']) ? "Đã bật phát hành file {$rp['display_name']}." : "Đã ẩn file {$rp['display_name']} khỏi app.";
                break;
            }
        }
        unset($rp);
        saveRemotePatches($patches);
    }

    elseif ($act === 'toggle_remote_patch_auto') {
        $patchId = trim((string)($_POST['patch_id'] ?? ''));
        $patches = getRemotePatches();
        foreach ($patches as &$rp) {
            if ((string)($rp['id'] ?? '') === $patchId) {
                $rp['auto_apply'] = empty($rp['auto_apply']);
                $rp['version'] = intval($rp['version'] ?? 1) + 1;
                $rp['updated_at'] = date('Y-m-d H:i:s');
                $msg = !empty($rp['auto_apply']) ? "Đã bật Tự động áp dụng cho {$rp['display_name']}." : "Đã tắt Tự động áp dụng cho {$rp['display_name']}.";
                break;
            }
        }
        unset($rp);
        saveRemotePatches($patches);
    }

    elseif ($act === 'delete_remote_patch') {
        $patchId = trim((string)($_POST['patch_id'] ?? ''));
        $patches = getRemotePatches();
        $kept = [];
        foreach ($patches as $rp) {
            if ((string)($rp['id'] ?? '') === $patchId) {
                $p = remotePatchStoragePath((string)($rp['storage_name'] ?? ''));
                if ($p !== null && is_file($p)) {
                    @unlink($p);
                }
                $msg = "Đã xóa file {$rp['display_name']} khỏi ServerKey.";
                continue;
            }
            $kept[] = $rp;
        }
        saveRemotePatches($kept);
    }

    // 10b. Quản lý trạng thái Đang ổn định / Bảo trì cho từng file mod preset (.3105)
    elseif ($act === 'save_preset_policies') {
        $statusesIn = is_array($_POST['preset_status'] ?? null) ? $_POST['preset_status'] : [];
        $messagesIn = is_array($_POST['preset_message'] ?? null) ? $_POST['preset_message'] : [];
        $newPolicies = [];
        $maintCount = 0;
        foreach (CoreEngine::BUNDLED_PRESETS as $fname) {
            $rawSt = strtolower(trim((string)($statusesIn[$fname] ?? 'stable')));
            $st = ($rawSt === 'maintenance') ? 'maintenance' : 'stable';
            if ($st === 'maintenance') {
                $maintCount++;
            }
            $newPolicies[$fname] = [
                'status' => $st,
                'message' => trim((string)($messagesIn[$fname] ?? '')),
            ];
        }
        $settings['preset_policies'] = $newPolicies;
        saveSettings($settings);
        addLog('PRESET_POLICY', $actor, 'Cập nhật trạng thái ' . count($newPolicies) . " file mod (Bảo trì: {$maintCount})");
        $msg = $maintCount > 0
            ? "Đã lưu trạng thái file mod ({$maintCount} file đang Bảo trì)."
            : 'Đã lưu trạng thái: tất cả file mod đều Đang ổn định.';
    } elseif ($act === 'toggle_bundled_removed') {
        $fileName = basename(trim((string)($_POST['file_name'] ?? '')));
        if ($fileName === '') {
            $err = 'Thiếu tên file mod cũ cần thao tác.';
        } else {
            $removed = getRemovedBundledPresets();
            if (in_array($fileName, $removed, true)) {
                $removed = array_values(array_filter($removed, fn($x) => $x !== $fileName && $x !== '__ALL__'));
                saveRemovedBundledPresets($removed);
                addLog('BUNDLED_RESTORE', 'admin', "Khôi phục file mod cũ về app: {$fileName}");
                $msg = "Đã khôi phục file cũ {$fileName} về lại app.";
            } else {
                $removed[] = $fileName;
                saveRemovedBundledPresets($removed);
                addLog('BUNDLED_REMOVE', 'admin', "Xóa file mod cũ khỏi app: {$fileName}");
                $msg = "Đã đánh dấu xóa {$fileName} — app sẽ tự gỡ bỏ khi đồng bộ.";
            }
        }
    } elseif ($act === 'bulk_bundled_removed') {
        $mode = trim((string)($_POST['bulk_mode'] ?? ''));
        $cat = trim((string)($_POST['bulk_category'] ?? ''));
        $allPresets = CoreEngine::resolvePresetPolicies($settings);
        $removed = getRemovedBundledPresets();
        $targets = [];
        foreach ($allPresets as $pItem) {
            $fn = basename((string)($pItem['file_name'] ?? ''));
            if ($fn === '') continue;
            if ($cat !== '') {
                $fnLower = strtolower($fn);
                if (str_contains($fnLower, 'ff_thuong') || str_contains($fnLower, 'ffth')) {
                    $gKey = 'ffth';
                } elseif (str_contains($fnLower, 'ff_max') || str_contains($fnLower, 'ffmax')) {
                    $gKey = 'ffm';
                } else {
                    $gKey = 'ffvn';
                }
                if ($gKey !== $cat) continue;
            }
            $targets[] = $fn;
        }
        if ($mode === 'remove') {
            $merged = array_values(array_unique(array_merge($removed, $targets, $cat === '' ? ['__ALL__'] : [])));
            saveRemovedBundledPresets($merged);
            addLog('BUNDLED_BULK_REMOVE', 'admin', "Xóa hàng loạt " . count($targets) . " file cũ khỏi app" . ($cat ? " ({$cat})" : ''));
            $msg = "Đã đánh dấu xóa " . count($targets) . " file cũ khỏi app.";
        } elseif ($mode === 'restore') {
            $targetSet = array_flip($targets);
            $remaining = array_values(array_filter($removed, fn($x) => $x !== '__ALL__' && !isset($targetSet[$x])));
            saveRemovedBundledPresets($remaining);
            addLog('BUNDLED_BULK_RESTORE', 'admin', "Khôi phục hàng loạt " . count($targets) . " file cũ về app" . ($cat ? " ({$cat})" : ''));
            $msg = "Đã khôi phục " . count($targets) . " file cũ về lại app.";
        }
    }

    // 11. Quản lý Build Hash Manifests (Anti-Patch / Anti-Re-Sign)
    elseif ($act === 'add_build_manifest') {
        $pkgId = trim($_POST['package_id'] ?? '');
        $ver = trim($_POST['version'] ?? '');
        $bld = trim($_POST['build'] ?? '');
        $appHash = strtolower(trim($_POST['app_hash'] ?? ''));
        $secHash = strtolower(trim($_POST['sec_hash'] ?? ''));
        $note = trim($_POST['note'] ?? 'Manual entry');
        if ($pkgId === '' || $ver === '' || !preg_match('/^[0-9a-f]{64}$/', $appHash) || !preg_match('/^[0-9a-f]{64}$/', $secHash)) {
            $error = 'Vui lòng nhập đúng Package ID, Version và đủ 64 ký tự hex SHA-256 cho App & Dylib.';
        } else {
            $manifests = getBuildManifests();
            $manifests[] = [
                'package_id' => $pkgId,
                'version' => $ver,
                'build' => $bld,
                'app_hash' => $appHash,
                'sec_hash' => $secHash,
                'active' => true,
                'revoked' => false,
                'registered_at' => date('Y-m-d H:i:s'),
                'note' => $note,
            ];
            saveBuildManifests($manifests);
            addLog('MANIFEST_ADD', $actor, "Thêm Build Hash {$pkgId} v{$ver}");
            $msg = "Đã đăng ký Build Hash hợp lệ cho {$pkgId} v{$ver}.";
        }
    }

    elseif ($act === 'toggle_manifest_revoke') {
        $idx = intval($_POST['manifest_idx'] ?? -1);
        $manifests = getBuildManifests();
        if (isset($manifests[$idx])) {
            $rev = !empty($manifests[$idx]['revoked']);
            $manifests[$idx]['revoked'] = !$rev;
            $manifests[$idx]['active'] = $rev;
            saveBuildManifests($manifests);
            addLog('MANIFEST_TOGGLE', $actor, ($rev ? 'Khôi phục' : 'Thu hồi') . ' build ' . ($manifests[$idx]['version'] ?? ''));
            $msg = $rev ? 'Đã khôi phục bản build.' : 'Đã thu hồi bản build!';
        }
    }

    elseif ($act === 'delete_manifest') {
        $idx = intval($_POST['manifest_idx'] ?? -1);
        $manifests = getBuildManifests();
        if (isset($manifests[$idx])) {
            array_splice($manifests, $idx, 1);
            saveBuildManifests($manifests);
            $msg = 'Đã xóa bản ghi Build Hash.';
        }
    }

    // 12. Ban / Gỡ Ban thiết bị vĩnh viễn theo HWID máy
    elseif ($act === 'ban_device') {
        $hwidToBan = trim((string)($_POST['hwid'] ?? ''));
        $reason = trim((string)($_POST['reason'] ?? 'Vi phạm điều khoản sử dụng / Can thiệp hệ thống'));
        $sourceKey = trim((string)($_POST['source_key'] ?? ''));
        if ($hwidToBan === '') {
            $error = 'Vui lòng nhập mã HWID thiết bị cần Ban!';
        } else {
            banDeviceHwid($hwidToBan, $reason, $actor, $sourceKey);
            addLog('BAN_HWID', $actor, "Đã BAN thiết bị HWID {$hwidToBan} (Lý do: {$reason})", null, $hwidToBan);
            $msg = "Đã BAN vĩnh viễn thiết bị HWID: {$hwidToBan}!";
        }
    }

    elseif ($act === 'unban_device') {
        $hwidToUnban = trim((string)($_POST['hwid'] ?? ''));
        if ($hwidToUnban !== '' && unbanDeviceHwid($hwidToUnban)) {
            addLog('UNBAN_HWID', $actor, "Đã gỡ Ban thiết bị HWID {$hwidToUnban}", null, $hwidToUnban);
            $msg = "Đã gỡ Ban cho thiết bị HWID: {$hwidToUnban}!";
        }
    }

    // PRG Pattern (Post/Redirect/Get): Chuyển hướng trình duyệt sang GET để F5 không bao giờ bị tạo key lặp lại
    if (!empty($msg)) {
        $_SESSION['flash_msg'] = $msg;
    }
    if (!empty($error)) {
        $_SESSION['flash_error'] = $error;
    }

    $tabParam = 'keysTab';
    $returnTab = trim((string)($_POST['return_tab'] ?? ''));
    if (in_array($returnTab, ['keysTab', 'securityTab', 'usersTab', 'settingsTab', 'logsTab'], true)) {
        $tabParam = $returnTab;
    } elseif (in_array($act, ['add_user', 'delete_user', 'toggle_status', 'reset_hwid', 'kick_user_session', 'extend_user'])) {
        $tabParam = 'usersTab';
    } elseif (in_array($act, ['update_settings', 'reset_master_hwid'])) {
        $tabParam = 'settingsTab';
    } elseif (in_array($act, ['update_security_policy', 'upsert_package_policy', 'delete_package_policy', 'upload_remote_patch', 'toggle_remote_patch', 'toggle_remote_patch_auto', 'delete_remote_patch', 'save_preset_policies', 'toggle_bundled_removed', 'bulk_bundled_removed', 'add_build_manifest', 'toggle_manifest_revoke', 'delete_manifest', 'ban_device', 'unban_device'])) {
        $tabParam = 'securityTab';
    }

    header('Location: admin.php?tab=' . $tabParam);
    exit;
}

$allUsers = getUsers();
$allKeys = getKeys();
$allLogs = readJsonFile(LOGS_FILE, []);
$allManifests = getBuildManifests();
$allRemotePatches = getRemotePatches();
$presetPoliciesView = CoreEngine::resolvePresetPolicies($settings);
$removedBundledList = getRemovedBundledPresets();
$removedBundledSet = array_flip($removedBundledList);
$allBannedDevices = getBannedDevices();
$bannedHwidMap = [];
foreach ($allBannedDevices as $bd) {
    if (!empty($bd['active']) && !empty($bd['hwid'])) {
        $bannedHwidMap[strtolower(trim((string)$bd['hwid']))] = $bd;
    }
}
$isServerOpenGlobal = !empty($settings['server_open']) && empty($settings['system_paused']);

$search = strtolower(trim($_GET['q'] ?? ''));
$keySearch = strtolower(trim($_GET['key_q'] ?? ''));
if (!empty($search)) {
    $filteredUsers = [];
    foreach ($allUsers as $u) {
        if (strpos(strtolower($u['username']), $search) !== false || strpos(strtolower($u['hwid'] ?? ''), $search) !== false) {
            $filteredUsers[] = $u;
        }
    }
} else {
    $filteredUsers = $allUsers;
}

$totalUsers = count($allUsers);
$activeUsers = count(array_filter($allUsers, function($u) { return !empty($u['is_active']); }));
$totalKeys = count($allKeys);
$unusedKeys = count(array_filter($allKeys, function($k) { return empty($k['is_used']); }));
$nowTs = time();
$activeRunningKeysCount = 0;
foreach ($allKeys as $k) {
    if (isKeyActiveNow($k, $nowTs)) {
        $activeRunningKeysCount++;
    }
}
$totalConnectedDevices = 0;
foreach ($allKeys as $k) {
    if (!empty($k['devices']) && is_array($k['devices'])) {
        $totalConnectedDevices += count($k['devices']);
    }
}
?>
<!DOCTYPE html>
<html lang="vi">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>Quản Trị Hệ Thống - <?= htmlspecialchars($settings['app_name']) ?></title>
    <link rel="preconnect" href="https://fonts.googleapis.com">
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
    <link href="https://fonts.googleapis.com/css2?family=Plus+Jakarta+Sans:wght@300;400;500;600;700;800&display=swap" rel="stylesheet">
    <link rel="stylesheet" href="https://cdnjs.cloudflare.com/ajax/libs/font-awesome/6.5.1/css/all.min.css">
    <style>
        :root {
            --bg-base: #0a0b10;
            --bg-surface: #12141c;
            --bg-card: #181b26;
            --bg-input: #0e1017;
            --border-color: rgba(147, 51, 234, 0.2);
            --border-focus: #a855f7;
            --primary: #9333ea;
            --accent-cyan: #06b6d4;
            --accent-green: #10b981;
            --accent-red: #ef4444;
            --text-main: #f8fafc;
            --text-muted: #94a3b8;
            --radius-md: 10px;
            --radius-lg: 16px;
        }
        * { margin: 0; padding: 0; box-sizing: border-box; font-family: 'Plus Jakarta Sans', sans-serif; }
        body { background: var(--bg-base); color: var(--text-main); min-height: 100vh; font-size: 14px; }
        .login-wrap { min-height: 100vh; display: flex; align-items: center; justify-content: center; padding: 20px; }
        .login-box { width: 100%; max-width: 400px; background: var(--bg-surface); border: 1px solid var(--border-color); border-radius: var(--radius-lg); padding: 32px; box-shadow: 0 20px 40px rgba(0,0,0,0.6); }
        .admin-nav { background: var(--bg-surface); border-bottom: 1px solid var(--border-color); padding: 14px 24px; display: flex; justify-content: space-between; align-items: center; position: sticky; top: 0; z-index: 100; }
        .nav-brand { font-size: 18px; font-weight: 800; display: flex; align-items: center; gap: 10px; color: #fff; }
        .nav-links { display: flex; gap: 12px; align-items: center; }
        .nav-btn { background: rgba(255,255,255,0.06); border: 1px solid rgba(255,255,255,0.1); color: #cbd5e1; padding: 7px 14px; border-radius: var(--radius-md); text-decoration: none; font-size: 13px; font-weight: 600; transition: all 0.2s; }
        .nav-btn:hover { background: rgba(255,255,255,0.12); color: #fff; }
        .nav-btn.logout { color: #fca5a5; border-color: rgba(239,68,68,0.3); }
        .container { max-width: 1460px; margin: 0 auto; padding: 20px 24px; }
        .stats-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 16px; margin-bottom: 24px; }
        .stat-card { background: var(--bg-surface); border: 1px solid var(--border-color); border-radius: var(--radius-md); padding: 18px 20px; display: flex; align-items: center; justify-content: space-between; }
        .stat-val { font-size: 26px; font-weight: 800; color: #fff; margin-top: 4px; }
        .stat-lbl { font-size: 12.5px; color: var(--text-muted); font-weight: 500; }
        .stat-icon { width: 44px; height: 44px; border-radius: 10px; display: flex; align-items: center; justify-content: center; font-size: 18px; }
        .icon-purple { background: rgba(147, 51, 234, 0.15); color: #c084fc; }
        .icon-green { background: rgba(16, 185, 129, 0.15); color: #34d399; }
        .icon-cyan { background: rgba(6, 182, 212, 0.15); color: #22d3ee; }
        .tabs { display: flex; gap: 8px; margin-bottom: 20px; border-bottom: 1px solid rgba(255,255,255,0.08); padding-bottom: 12px; overflow-x: auto; }
        .tab-btn { background: none; border: none; color: var(--text-muted); font-size: 14px; font-weight: 600; padding: 8px 16px; border-radius: var(--radius-md); cursor: pointer; transition: all 0.2s; white-space: nowrap; }
        .tab-btn.active { background: var(--primary); color: #fff; }
        .content-card { background: var(--bg-surface); border: 1px solid var(--border-color); border-radius: var(--radius-lg); padding: 22px; margin-bottom: 24px; }
        .card-header { display: flex; justify-content: space-between; align-items: center; margin-bottom: 18px; flex-wrap: wrap; gap: 12px; }
        .card-title { font-size: 16px; font-weight: 700; color: #f1f5f9; display: flex; align-items: center; gap: 8px; }
        .table-responsive { width: 100%; overflow-x: auto; -webkit-overflow-scrolling: touch; }
        table { width: 100%; border-collapse: collapse; text-align: left; }
        th { background: rgba(255,255,255,0.03); color: var(--text-muted); font-weight: 600; font-size: 12px; padding: 11px 10px; border-bottom: 1px solid rgba(255,255,255,0.08); }
        td { padding: 11px 10px; border-bottom: 1px solid rgba(255,255,255,0.04); font-size: 12.5px; color: #cbd5e1; vertical-align: middle; }
        .keys-table th, .keys-table td { padding: 10px 8px; }
        .keys-table .code-box { padding: 4px 8px; font-size: 11.5px; letter-spacing: 0.2px; }
        tr:hover td { background: rgba(255,255,255,0.02); }
        .badge { display: inline-block; padding: 4px 10px; border-radius: 999px; font-size: 11px; font-weight: 700; }
        .badge-active { background: rgba(16, 185, 129, 0.15); color: #34d399; }
        .badge-blocked { background: rgba(239, 68, 68, 0.15); color: #f87171; }
        .badge-vip { background: rgba(147, 51, 234, 0.2); color: #c084fc; }
        .badge-member { background: rgba(148, 163, 184, 0.15); color: #cbd5e1; }
        .form-row { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 14px; margin-bottom: 16px; }
        .form-group { margin-bottom: 14px; }
        .form-label { display: block; font-size: 12.5px; font-weight: 600; color: #cbd5e1; margin-bottom: 6px; }
        .form-input, .form-select { width: 100%; background: var(--bg-input); border: 1px solid rgba(255,255,255,0.1); border-radius: var(--radius-md); padding: 10px 14px; color: #fff; font-size: 13.5px; outline: none; }
        .form-input:focus, .form-select:focus { border-color: var(--border-focus); }
        .btn { padding: 8px 14px; border-radius: var(--radius-md); font-size: 12.5px; font-weight: 600; cursor: pointer; border: none; display: inline-flex; align-items: center; gap: 6px; transition: all 0.2s; text-decoration: none; }
        .btn-primary { background: var(--primary); color: #fff; }
        .btn-primary:hover { background: #a855f7; }
        .btn-danger { background: rgba(239,68,68,0.2); color: #f87171; }
        .btn-danger:hover { background: #ef4444; color: #fff; }
        .btn-success { background: rgba(16,185,129,0.18); color: #34d399; border: 1px solid rgba(16,185,129,0.35); }
        .btn-success:hover { background: #10b981; color: #fff; }
        .btn-warning { background: rgba(245,158,11,0.18); color: #fbbf24; border: 1px solid rgba(245,158,11,0.35); }
        .btn-warning:hover { background: #f59e0b; color: #111827; }
        .btn-sm { padding: 5px 10px; font-size: 11.5px; }
        .hour-chip { background: rgba(6,182,212,0.12); color: #22d3ee; border: 1px solid rgba(6,182,212,0.28); border-radius: 6px; padding: 4px 9px; font-size: 11.5px; font-weight: 700; cursor: pointer; transition: all 0.15s; }
        .hour-chip:hover { background: rgba(6,182,212,0.28); color: #fff; }
        .extend-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(300px, 100%), 1fr)); gap: 16px; }
        .extend-subcard { background: rgba(255,255,255,0.025); border: 1px solid rgba(255,255,255,0.08); border-radius: var(--radius-md); padding: 16px; }
        .alert { padding: 12px 16px; border-radius: var(--radius-md); margin-bottom: 20px; font-size: 13.5px; }
        .alert-success { background: rgba(16,185,129,0.15); border: 1px solid #10b981; color: #6ee7b7; }
        .alert-error { background: rgba(239,68,68,0.15); border: 1px solid #ef4444; color: #fca5a5; }
        .code-box { font-family: ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace; background: var(--bg-input); padding: 5px 10px; border-radius: 6px; font-size: 12px; color: #22d3ee; white-space: nowrap; display: inline-block; user-select: all; letter-spacing: 0.5px; border: 1px solid rgba(34, 211, 238, 0.2); }
        @media (max-width: 768px) {
            .navbar { padding: 10px 14px; flex-wrap: wrap; gap: 8px; }
            .nav-right { width: 100%; justify-content: space-between; flex-wrap: wrap; gap: 6px; }
            .container { padding: 12px 10px; }
            .content-card { padding: 14px 12px; border-radius: 12px; margin-bottom: 14px; }
            .card-title { font-size: 14.5px; }
            .preset-mobile-table thead { display: none; }
            .preset-mobile-table,
            .preset-mobile-table tbody,
            .preset-mobile-table tr,
            .preset-mobile-table td {
                display: block;
                width: 100%;
                box-sizing: border-box;
            }
            .preset-mobile-table tr {
                background: rgba(255,255,255,0.03);
                border: 1px solid rgba(255,255,255,0.09);
                border-radius: 12px;
                padding: 12px;
                margin-bottom: 10px;
            }
            .preset-mobile-table td {
                padding: 5px 0;
                border-bottom: none;
                white-space: normal !important;
                word-break: break-word;
            }
            .preset-mobile-table td[data-label]::before {
                content: attr(data-label);
                display: block;
                font-size: 10.5px;
                font-weight: 700;
                color: var(--text-muted);
                text-transform: uppercase;
                letter-spacing: 0.4px;
                margin-bottom: 4px;
            }
            .preset-mobile-table .form-input {
                min-width: 0 !important;
                width: 100%;
            }
        }
    </style>
</head>
<body>

<?php if (!$isLoggedIn): ?>
    <div class="login-wrap">
        <div class="login-box" style="text-align: center;">
            <div style="margin-bottom: 16px;">
                <img src="assets/logo.png" alt="Ben App Vip" style="width: 72px; height: 72px; border-radius: 50%; box-shadow: 0 0 25px rgba(168, 85, 247, 0.45); border: 2px solid rgba(168, 85, 247, 0.5);">
            </div>
            <h2 style="font-size: 22px; font-weight: 800; margin-bottom: 4px; color: #fff; letter-spacing: 0.5px;">Ben App Vip</h2>
            <p style="font-size: 11px; font-weight: 700; color: #22d3ee; letter-spacing: 1.5px; text-transform: uppercase; margin-bottom: 22px;">Cổng Quản Trị Server Key iOS</p>

            <?php if (!empty($error)): ?>
                <div class="alert alert-error" style="text-align: left;"><?= htmlspecialchars($error) ?></div>
            <?php endif; ?>

            <form method="POST" id="adminLoginForm" style="text-align: left;">
                <?= csrfField() ?>
                <input type="hidden" name="action" value="admin_login">
                <input type="hidden" name="device_fp" id="adminDeviceFp" value="">
                <div class="form-group">
                    <label class="form-label"><i class="fa-solid fa-user-shield"></i> Tài khoản Quản Trị</label>
                    <input type="text" name="username" class="form-input" required autocomplete="username" placeholder="Nhập tài khoản admin">
                </div>
                <div class="form-group">
                    <label class="form-label"><i class="fa-solid fa-lock"></i> Mật khẩu Quản Trị</label>
                    <input type="password" name="password" class="form-input" required autocomplete="current-password" placeholder="Nhập mật khẩu admin">
                </div>
                <button type="submit" class="btn btn-primary" style="width: 100%; padding: 12px; justify-content: center; font-size: 14px; font-weight: 700; margin-top: 10px;">
                    <i class="fa-solid fa-right-to-bracket"></i> ĐĂNG NHẬP HỆ THỐNG
                </button>
            </form>
            <div style="margin-top: 14px; font-size: 11.5px; color: #94a3b8; background: rgba(6, 182, 212, 0.08); border: 1px solid rgba(6, 182, 212, 0.25); padding: 8px 10px; border-radius: 8px;">
                <i class="fa-solid fa-laptop-code" style="color: #22d3ee;"></i> Bảo mật 1 Thiết Bị: Mỗi tài khoản chỉ được phép đăng nhập cố định trên 1 thiết bị (HWID).
            </div>
            <div style="text-align: center; margin-top: 18px; border-top: 1px solid rgba(255,255,255,0.06); padding-top: 16px;">
                <a href="https://zypherle.shop/admin.php?tab=keysTab" target="_blank" style="color: #22d3ee; text-decoration: none; font-size: 12.5px; font-weight: 600;">
                    <i class="fa-solid fa-globe"></i> BEN APP VIP Server Key
                </a>
            </div>
        </div>
    </div>
    <script>
        (function() {
            function computeAdminDeviceFp() {
                var lid = '';
                try {
                    lid = localStorage.getItem('phucvn_srv_local_id') || '';
                    if (!lid) {
                        if (window.crypto && window.crypto.getRandomValues) {
                            var buf = new Uint8Array(16);
                            window.crypto.getRandomValues(buf);
                            lid = Array.from(buf, function(b) { return ('0' + b.toString(16)).slice(-2); }).join('');
                        } else {
                            lid = String(Date.now()) + '-' + Math.random().toString(36).slice(2) + '-' + Math.random().toString(36).slice(2);
                        }
                        localStorage.setItem('phucvn_srv_local_id', lid);
                    }
                } catch (e) {
                    lid = 'nolocal';
                }
                var tz = '';
                try { tz = Intl.DateTimeFormat().resolvedOptions().timeZone || ''; } catch (e) {}
                var fp = [
                    lid,
                    navigator.platform || '',
                    (screen && screen.width ? screen.width : 0) + 'x' + (screen && screen.height ? screen.height : 0),
                    navigator.hardwareConcurrency || 0,
                    tz
                ].join('|');
                var el = document.getElementById('adminDeviceFp');
                if (el) el.value = fp;
            }
            computeAdminDeviceFp();
            var form = document.getElementById('adminLoginForm');
            if (form) {
                form.addEventListener('submit', computeAdminDeviceFp);
            }
        })();
    </script>

<?php else: ?>
    <nav class="admin-nav">
        <div class="nav-brand">
            <i class="fa-solid fa-server" style="color: var(--primary);"></i>
            <span><?= htmlspecialchars($settings['app_name']) ?> <span style="font-size: 11px; color: var(--accent-cyan); font-weight: normal;">Control Center</span></span>
        </div>
        <div class="nav-links">
            <span style="font-size: 12.5px; color: #cbd5e1; display: inline-flex; align-items: center; gap: 6px; margin-right: 6px;">
                <i class="fa-solid fa-user-shield" style="color: #34d399;"></i>
                <strong style="color: #fff;"><?= htmlspecialchars($_SESSION['admin_current_user'] ?? $settings['admin_user']) ?></strong>
            </span>
            <a href="https://zypherle.shop/admin.php?tab=keysTab" target="_blank" class="nav-btn"><i class="fa-solid fa-globe"></i> BEN APP VIP</a>
            <a href="admin.php?action=logout" class="nav-btn logout"><i class="fa-solid fa-power-off"></i> Đăng Xuất</a>
        </div>
    </nav>

    <div class="container">
        <?php if (!empty($msg)): ?>
            <div class="alert alert-success"><i class="fa-solid fa-check"></i> <?= htmlspecialchars($msg) ?></div>
        <?php endif; ?>
        <?php if (!empty($error)): ?>
            <div class="alert alert-error"><i class="fa-solid fa-exclamation-triangle"></i> <?= htmlspecialchars($error) ?></div>
        <?php endif; ?>

        <!-- Stats Grid -->
        <div class="stats-grid">
            <div class="stat-card">
                <div>
                    <div class="stat-lbl">Tổng Tài Khoản</div>
                    <div class="stat-val"><?= $totalUsers ?></div>
                </div>
                <div class="stat-icon icon-purple"><i class="fa-solid fa-users"></i></div>
            </div>
            <div class="stat-card">
                <div>
                    <div class="stat-lbl">Kho Key Khả Dụng</div>
                    <div class="stat-val"><?= $unusedKeys ?> <span style="font-size: 13px; color: var(--text-muted); font-weight: normal;">/ <?= $totalKeys ?></span></div>
                </div>
                <div class="stat-icon icon-cyan"><i class="fa-solid fa-key"></i></div>
            </div>
            <div class="stat-card">
                <div>
                    <div class="stat-lbl">Thiết Bị Đang Kết Nối</div>
                    <div class="stat-val"><?= $totalConnectedDevices ?></div>
                </div>
                <div class="stat-icon icon-green"><i class="fa-solid fa-mobile-screen"></i></div>
            </div>
        </div>

        <!-- Navigation Tabs -->
        <div class="tabs">
            <button class="tab-btn active" onclick="switchTab('keysTab', this)"><i class="fa-solid fa-key"></i> Tạo & Quản Lý 5 Loại Key</button>
            <button class="tab-btn" onclick="switchTab('securityTab', this)">
                <i class="fa-solid fa-shield-halved"></i> Server & Cập Nhật
                <?php if (!$isServerOpenGlobal): ?>
                    <span class="badge badge-blocked" style="margin-left:4px;">CLOSED</span>
                <?php elseif (!empty($settings['force_update'])): ?>
                    <span class="badge" style="background:rgba(245,158,11,0.2);color:#fbbf24;margin-left:4px;">UPDATE</span>
                <?php endif; ?>
            </button>
            <button class="tab-btn" onclick="switchTab('usersTab', this)"><i class="fa-solid fa-users-gear"></i> Quản Lý Tài Khoản</button>
            <button class="tab-btn" onclick="switchTab('settingsTab', this)"><i class="fa-solid fa-sliders"></i> Cài Đặt Hệ Thống</button>
            <button class="tab-btn" onclick="switchTab('logsTab', this)"><i class="fa-solid fa-clock-rotate-left"></i> Nhật Ký Bảo Mật</button>
        </div>

        <!-- TAB 1: 5 LOẠI KEY -->
        <div id="keysTab" class="tab-pane">
            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-plus-circle"></i> Tạo Mã Key Bản Quyền (Tùy Chỉnh Giới Hạn Thiết Bị)</span>
                </div>
                <form method="POST">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="create_key">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Chọn Loại Thời Hạn</label>
                            <select name="key_duration" class="form-select" style="font-weight: 700; color: #22d3ee;">
                                <option value="1h">⚡ 1 Giờ (Dùng thử ngắn hạn)</option>
                                <option value="1d">⭐ 1 Ngày (24 Giờ)</option>
                                <option value="7d">🔥 7 Ngày (1 Tuần)</option>
                                <option value="30d" selected>💎 30 Ngày (1 Tháng)</option>
                                <option value="permanent">👑 Vĩnh Viễn (Lifetime Trọn Đời)</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Số Thiết Bị Tối Đa (Max Devices)</label>
                            <select name="max_devices" class="form-select" style="font-weight: 700; color: #34d399;">
                                <option value="1" selected>📱 1 Thiết bị (Mặc định)</option>
                                <option value="2">📱📱 2 Thiết bị (Gói 2 máy)</option>
                                <option value="3">📱 3 Thiết bị</option>
                                <option value="5">📱 5 Thiết bị</option>
                                <option value="10">📱 10 Thiết bị</option>
                                <option value="0">🌐 Không giới hạn thiết bị</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Gói Bản Quyền</label>
                            <select name="key_role" class="form-select">
                                <option value="vip">VIP Member (Toàn bộ tính năng)</option>
                                <option value="member">Thành Viên Thường</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Số Lượng Key Cần Tạo</label>
                            <input type="number" name="quantity" class="form-input" value="1" min="1" max="50">
                        </div>
                    </div>
                    <button type="submit" class="btn btn-primary"><i class="fa-solid fa-key"></i> Sinh Mã Key Ngay</button>
                </form>
            </div>

            <?php if (!empty($newlyCreatedKeys)): 
                $allKeysText = implode("\n", $newlyCreatedKeys);
            ?>
                <!-- BẢNG MÃ KEY VỪA TẠO & NÚT SAO CHÉP TẤT CẢ -->
                <div id="newlyCreatedKeysCard" class="content-card" style="border: 2px solid #a855f7; box-shadow: 0 0 30px rgba(168, 85, 247, 0.4); background: linear-gradient(180deg, rgba(168, 85, 247, 0.16) 0%, var(--bg-surface) 100%); margin-bottom: 24px;">
                    <div class="card-header" style="border-bottom: 1px solid rgba(168, 85, 247, 0.3); padding-bottom: 14px; margin-bottom: 16px;">
                        <div>
                            <span class="card-title" style="color: #f3e8ff; font-size: 17px; font-weight: 800;">
                                <i class="fa-solid fa-circle-check" style="color: #34d399; font-size: 20px;"></i>
                                Danh Sách <?= count($newlyCreatedKeys) ?> Mã Key Vừa Tạo Mới
                            </span>
                            <div style="font-size: 12.5px; color: var(--text-muted); margin-top: 5px;">
                                Thời hạn: <strong style="color: #38bdf8;"><?= htmlspecialchars($newlyCreatedMeta['duration'] ?? '') ?></strong> • 
                                Giới hạn: <strong style="color: #34d399;"><?= htmlspecialchars($newlyCreatedMeta['devices'] ?? '') ?></strong> • 
                                Gói: <span class="badge badge-vip"><?= htmlspecialchars($newlyCreatedMeta['role'] ?? 'VIP') ?></span>
                            </div>
                        </div>

                        <div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap;">
                            <!-- NÚT SAO CHÉP TẤT CẢ KEY VỪA TẠO -->
                            <button type="button" class="btn btn-primary" id="copyAllKeysBtn" onclick="copyAllCreatedKeys()" style="background: linear-gradient(135deg, #9333ea, #06b6d4); font-weight: 700; padding: 9px 18px; font-size: 13.5px; box-shadow: 0 4px 15px rgba(147, 51, 234, 0.45); cursor: pointer;">
                                <i class="fa-solid fa-copy"></i> Sao Chép Tất Cả Key Vừa Tạo (<?= count($newlyCreatedKeys) ?>)
                            </button>

                            <button type="button" class="btn btn-sm" style="background: rgba(255,255,255,0.08); color: var(--text-muted);" onclick="document.getElementById('newlyCreatedKeysCard').style.display='none'" title="Đóng bảng này">
                                <i class="fa-solid fa-xmark"></i> Đóng
                            </button>
                        </div>
                    </div>

                    <!-- Khung xem nhanh danh sách key (mỗi key 1 dòng) -->
                    <div style="margin-bottom: 16px;">
                        <div style="display: flex; justify-content: space-between; align-items: center; margin-bottom: 6px;">
                            <label class="form-label" style="margin-bottom: 0; font-size: 11.5px; color: #cbd5e1;">
                                <i class="fa-solid fa-list"></i> Danh sách dạng văn bản (Click vào để bôi đen toàn bộ):
                            </label>
                            <span style="font-size: 11px; color: var(--text-muted);"><?= count($newlyCreatedKeys) ?> dòng</span>
                        </div>
                        <textarea id="allCreatedKeysTextarea" readonly style="width: 100%; height: <?= min(200, max(72, count($newlyCreatedKeys) * 26 + 22)) ?>px; background: rgba(0,0,0,0.45); border: 1px solid rgba(168, 85, 247, 0.3); border-radius: var(--radius-md); padding: 10px 14px; color: #22d3ee; font-family: ui-monospace, SFMono-Regular, Consolas, monospace; font-size: 13px; line-height: 1.6; resize: vertical; outline: none;" onclick="this.select();"><?= htmlspecialchars($allKeysText) ?></textarea>
                    </div>

                    <!-- Bảng chi tiết từng key vừa tạo -->
                    <div class="table-responsive" style="max-height: 320px; overflow-y: auto;">
                        <table>
                            <thead>
                                <tr>
                                    <th style="width: 50px;">STT</th>
                                    <th style="min-width: 250px;">MÃ KEY</th>
                                    <th>THỜI HẠN</th>
                                    <th>GIỚI HẠN MÁY</th>
                                    <th>GÓI</th>
                                    <th style="text-align: right;">THAO TÁC</th>
                                </tr>
                            </thead>
                            <tbody>
                                <?php foreach ($newlyCreatedKeys as $i => $nKey): ?>
                                    <tr>
                                        <td style="color: var(--text-muted); font-size: 12px; font-weight: 700;">#<?= $i + 1 ?></td>
                                        <td>
                                            <strong class="code-box" style="font-size: 13px; border-color: rgba(168, 85, 247, 0.45); color: #f3e8ff; background: rgba(147, 51, 234, 0.2);"><?= htmlspecialchars($nKey) ?></strong>
                                        </td>
                                        <td><strong style="color: #38bdf8;"><?= htmlspecialchars($newlyCreatedMeta['duration'] ?? '') ?></strong></td>
                                        <td><span style="color: #34d399; font-weight: 700;"><?= htmlspecialchars($newlyCreatedMeta['devices'] ?? '') ?></span></td>
                                        <td><span class="badge badge-vip"><?= htmlspecialchars($newlyCreatedMeta['role'] ?? 'VIP') ?></span></td>
                                        <td style="text-align: right;">
                                            <button type="button" class="btn btn-sm" style="padding: 5px 12px; background: rgba(255,255,255,0.08); color: #fff;" onclick="navigator.clipboard.writeText('<?= addslashes($nKey) ?>'); const o=this.innerHTML; this.innerHTML='<i class=\'fa-solid fa-check\' style=\'color: #34d399;\'></i> Đã chép'; setTimeout(()=>this.innerHTML=o, 1500);" title="Sao chép riêng key này">
                                                <i class="fa-regular fa-copy"></i> Sao chép
                                            </button>
                                        </td>
                                    </tr>
                                <?php endforeach; ?>
                            </tbody>
                        </table>
                    </div>
                </div>
            <?php endif; ?>

            <!-- CỘNG GIỜ CHO TẤT CẢ KEY ĐANG HOẠT ĐỘNG & KEY LẺ -->
            <div class="content-card" style="border-color: rgba(16, 185, 129, 0.28);">
                <div class="card-header">
                    <span class="card-title">
                        <i class="fa-solid fa-clock-rotate-left" style="color: #34d399;"></i> Cộng Giờ Gia Hạn Key (+ Giờ Hàng Loạt &amp; Key Lẻ)
                    </span>
                    <div style="display: flex; gap: 8px; flex-wrap: wrap;">
                        <span class="badge badge-active">
                            <i class="fa-solid fa-bolt"></i> Đang hoạt động: <?= $activeRunningKeysCount ?> key
                        </span>
                        <span class="badge" style="background: rgba(245,158,11,0.15); color: #fbbf24;">
                            <i class="fa-solid fa-sparkles"></i> Chưa kích hoạt: <?= $unusedKeys ?> key
                        </span>
                    </div>
                </div>

                <div class="extend-grid">
                    <!-- CỘT 1: CỘNG GIỜ TẤT CẢ KEY ĐANG HOẠT ĐỘNG -->
                    <div class="extend-subcard">
                        <div style="font-weight: 700; font-size: 14px; color: #34d399; margin-bottom: 6px; display: flex; align-items: center; gap: 6px;">
                            <i class="fa-solid fa-users-rays"></i> Cộng Giờ Tất Cả Key Đang Hoạt Động
                        </div>
                        <p style="font-size: 12px; color: var(--text-muted); margin-bottom: 12px; line-height: 1.5;">
                            Cộng nối tiếp số giờ vào hạn hiện tại của toàn bộ <strong style="color: #fff;"><?= $activeRunningKeysCount ?> key</strong> đang chạy (còn hạn, không khóa, không vĩnh viễn).
                        </p>

                        <form method="POST" onsubmit="return confirmBulkExtend(this, <?= (int)$activeRunningKeysCount ?>);">
                            <?= csrfField() ?>
                            <input type="hidden" name="action" value="extend_all_active_keys">
                            <input type="hidden" name="return_tab" value="keysTab">

                            <div class="form-group" style="margin-bottom: 10px;">
                                <label class="form-label">Chọn nhanh / nhập số giờ cộng thêm</label>
                                <div style="display: flex; gap: 6px; flex-wrap: wrap; margin-bottom: 8px;">
                                    <?php foreach ([1, 2, 3, 6, 12, 24, 48, 72] as $presetH): ?>
                                        <button type="button" class="hour-chip" onclick="setQuickHours('bulkAddHoursInput', <?= $presetH ?>)">+<?= $presetH ?>h</button>
                                    <?php endforeach; ?>
                                </div>
                                <div style="display: flex; gap: 8px; align-items: center;">
                                    <input type="number" id="bulkAddHoursInput" name="add_hours" class="form-input" value="2" min="0.1" max="8760" step="any" required style="font-weight: 700; color: #34d399;">
                                    <span style="color: var(--text-muted); font-size: 13px; white-space: nowrap;">giờ</span>
                                </div>
                            </div>

                            <label style="display: flex; align-items: center; gap: 8px; font-size: 12px; color: #cbd5e1; margin-bottom: 14px; cursor: pointer;">
                                <input type="checkbox" name="include_unused" value="1">
                                <span>Cộng thêm vào giờ dự phòng cho cả key chưa kích hoạt (<?= $unusedKeys ?>)</span>
                            </label>

                            <button type="submit" class="btn btn-success" style="width: 100%; justify-content: center; padding: 10px 14px; font-weight: 700;">
                                <i class="fa-solid fa-plus"></i> Cộng Giờ Tất Cả Key Đang Hoạt Động
                            </button>
                        </form>
                    </div>

                    <!-- CỘT 2: CỘNG GIỜ CHO KEY LẺ -->
                    <div class="extend-subcard">
                        <div style="font-weight: 700; font-size: 14px; color: #22d3ee; margin-bottom: 6px; display: flex; align-items: center; gap: 6px;">
                            <i class="fa-solid fa-key"></i> Cộng Giờ Cho Key Lẻ
                        </div>
                        <p style="font-size: 12px; color: var(--text-muted); margin-bottom: 12px; line-height: 1.5;">
                            Key đang chạy sẽ cộng nối tiếp vào hạn cũ; key chưa kích hoạt sẽ cộng vào giờ dự phòng; key đã hết hạn sẽ gia hạn lại từ bây giờ.
                        </p>

                        <form method="POST">
                            <?= csrfField() ?>
                            <input type="hidden" name="action" value="extend_key_hours">
                            <input type="hidden" name="return_tab" value="keysTab">

                            <div class="form-group" style="margin-bottom: 10px;">
                                <label class="form-label">Mã Key Lẻ Cần Cộng Giờ</label>
                                <input type="text" id="singleExtendKeyInput" name="key" list="extendableKeysDatalist" class="form-input" placeholder="Nhập hoặc chọn mã BENAPPVIP-..." required autocomplete="off" style="font-family: ui-monospace, SFMono-Regular, Consolas, monospace; color: #22d3ee;">
                                <datalist id="extendableKeysDatalist">
                                    <?php foreach (array_reverse($allKeys) as $optK):
                                        if (isKeyPermanentRecord($optK)) continue;
                                        $optInfo = formatKeyExpiryInfo($optK, $nowTs);
                                    ?>
                                        <option value="<?= htmlspecialchars($optK['key']) ?>"><?= htmlspecialchars($optInfo['label']) ?></option>
                                    <?php endforeach; ?>
                                </datalist>
                            </div>

                            <div class="form-group" style="margin-bottom: 14px;">
                                <label class="form-label">Số giờ cộng thêm cho Key này</label>
                                <div style="display: flex; gap: 6px; flex-wrap: wrap; margin-bottom: 8px;">
                                    <?php foreach ([1, 2, 3, 6, 12, 24, 48, 72] as $presetH): ?>
                                        <button type="button" class="hour-chip" onclick="setQuickHours('singleAddHoursInput', <?= $presetH ?>)">+<?= $presetH ?>h</button>
                                    <?php endforeach; ?>
                                </div>
                                <div style="display: flex; gap: 8px; align-items: center;">
                                    <input type="number" id="singleAddHoursInput" name="add_hours" class="form-input" value="2" min="0.1" max="8760" step="any" required style="font-weight: 700; color: #22d3ee;">
                                    <span style="color: var(--text-muted); font-size: 13px; white-space: nowrap;">giờ</span>
                                </div>
                            </div>

                            <button type="submit" class="btn btn-primary" style="width: 100%; justify-content: center; padding: 10px 14px; font-weight: 700;">
                                <i class="fa-solid fa-clock"></i> + Cộng Giờ Cho Key Lẻ Này
                            </button>
                        </form>
                    </div>
                </div>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title">
                        <i class="fa-solid fa-list-check"></i> Kho Mã Key Đã Tạo & Quản Lý Thiết Bị 
                        <span id="keyCountBadge" class="badge badge-member" style="font-size: 11.5px; margin-left: 8px;">
                            <?= count($allKeys) ?> key
                        </span>
                    </span>
                    <form method="POST" style="display:inline;" onsubmit="return confirm('CẢNH BÁO: Reset toàn bộ thiết bị của TẤT CẢ các key trong hệ thống? Khách hàng sẽ được phép kích hoạt lại trên máy mới.');">
                        <?= csrfField() ?>
                        <input type="hidden" name="action" value="reset_all_keys">
                        <button type="submit" class="btn btn-warning btn-sm" title="Reset tất cả thiết bị của mọi key">
                            <i class="fa-solid fa-arrows-rotate"></i> Reset Tất Cả Thiết Bị
                        </button>
                    </form>
                </div>

                <!-- THANH TÌM KIẾM VÀ BỘ LỌC KEY THÔNG MINH -->
                <div style="background: rgba(255,255,255,0.02); border: 1px solid rgba(255,255,255,0.06); border-radius: var(--radius-md); padding: 12px 14px; margin-bottom: 18px; display: flex; gap: 10px; align-items: center; flex-wrap: wrap; justify-content: space-between;">
                    <div style="display: flex; gap: 10px; align-items: center; flex: 1; min-width: 260px; max-width: 520px; position: relative;">
                        <i class="fa-solid fa-magnifying-glass" style="position: absolute; left: 12px; color: var(--text-muted); font-size: 13px; pointer-events: none;"></i>
                        <input type="text" id="searchKeyInput" class="form-input" placeholder="Tìm theo mã key, HWID thiết bị, gói..." style="padding-left: 36px; padding-right: 32px; height: 38px; font-size: 13px;" value="<?= htmlspecialchars($keySearch) ?>" oninput="filterKeys()" autocomplete="off">
                        <button type="button" id="clearSearchKeyBtn" style="position: absolute; right: 10px; background: none; border: none; color: var(--text-muted); cursor: pointer; display: none; padding: 4px;" title="Xóa tìm kiếm" onclick="clearKeySearch()">
                            <i class="fa-solid fa-xmark"></i>
                        </button>
                    </div>

                    <div style="display: flex; gap: 8px; align-items: center; flex-wrap: wrap;">
                        <!-- Lọc trạng thái -->
                        <select id="filterKeyStatus" class="form-select" style="width: auto; height: 38px; font-size: 12.5px; padding: 0 12px;" onchange="filterKeys()">
                            <option value="all">⚡ Tất cả trạng thái</option>
                            <option value="running">🟢 Đang hoạt động (còn hạn)</option>
                            <option value="unused">✨ Chưa dùng (0 máy)</option>
                            <option value="in_use">📱 Đang dùng</option>
                            <option value="full">🔒 Đã đủ máy</option>
                            <option value="infinite">♾️ Vô hạn máy</option>
                            <option value="expired">⌛ Đã hết hạn</option>
                            <option value="revoked">🚫 Đã khóa</option>
                        </select>

                        <!-- Lọc gói -->
                        <select id="filterKeyRole" class="form-select" style="width: auto; height: 38px; font-size: 12.5px; padding: 0 12px;" onchange="filterKeys()">
                            <option value="all">🧩 Tất cả gói Key</option>
                            <option value="vip">VIP</option>
                            <option value="member">Member</option>
                        </select>

                        <!-- Lọc thời hạn -->
                        <select id="filterKeyDuration" class="form-select" style="width: auto; height: 38px; font-size: 12.5px; padding: 0 12px;" onchange="filterKeys()">
                            <option value="all">⏱️ Tất cả thời hạn</option>
                            <option value="permanent">Vĩnh Viễn</option>
                            <option value="30d">30 Ngày</option>
                            <option value="7d">7 Ngày</option>
                            <option value="1d">1 Ngày</option>
                            <option value="1h">1 Giờ</option>
                        </select>

                        <button type="button" class="btn btn-sm" onclick="resetKeyFilters()" style="height: 38px; background: rgba(255,255,255,0.06); color: var(--text-muted);" title="Làm mới bộ lọc">
                            <i class="fa-solid fa-rotate-left"></i>
                        </button>
                    </div>
                </div>

                <div class="table-responsive">
                    <table class="keys-table">
                        <thead>
                            <tr>
                                <th style="white-space: nowrap;">MÃ KEY</th>
                                <th style="white-space: nowrap;">LOẠI THỜI HẠN</th>
                                <th style="white-space: nowrap;">GÓI</th>
                                <th style="white-space: nowrap;">TRẠNG THÁI &amp; GIỚI HẠN</th>
                                <th>THIẾT BỊ ĐÃ KÍCH HOẠT (HWID)</th>
                                <th style="white-space: nowrap;">NGÀY TẠO</th>
                                <th style="white-space: nowrap; text-align: right;">THAO TÁC</th>
                            </tr>
                        </thead>
                        <tbody id="keysTableBody">
                            <?php if (empty($allKeys)): ?>
                                <tr><td colspan="7" style="text-align: center; color: var(--text-muted); padding: 30px;">Chưa có mã key nào. Hãy chọn loại key ở trên để tạo.</td></tr>
                            <?php else: foreach (array_reverse($allKeys) as $k): 
                                $devCount = isset($k['devices']) && is_array($k['devices']) ? count($k['devices']) : 0;
                                $maxDev = isset($k['max_devices']) ? intval($k['max_devices']) : 1;
                                $hwidsJoined = '';
                                if (!empty($k['devices']) && is_array($k['devices'])) {
                                    $hwidsJoined = implode(' ', array_column($k['devices'], 'hwid'));
                                }
                                $statusSlug = 'in_use';
                                if ($maxDev === 0) {
                                    $statusSlug = 'infinite';
                                } elseif ($devCount === 0) {
                                    $statusSlug = 'unused';
                                } elseif ($devCount >= $maxDev) {
                                    $statusSlug = 'full';
                                }
                                $expInfo = formatKeyExpiryInfo($k, $nowTs);
                            ?>
                                <tr class="key-row" 
                                    data-key="<?= strtolower(htmlspecialchars($k['key'])) ?>"
                                    data-duration="<?= strtolower(htmlspecialchars($k['duration'] ?? ($k['days'] ?? ''))) ?>"
                                    data-role="<?= strtolower(htmlspecialchars($k['role'] ?? 'vip')) ?>"
                                    data-status="<?= $statusSlug ?>"
                                    data-life="<?= htmlspecialchars($expInfo['state']) ?>"
                                    data-hwids="<?= strtolower(htmlspecialchars($hwidsJoined)) ?>"
                                >
                                    <td style="white-space: nowrap;">
                                        <div style="display: inline-flex; align-items: center; gap: 6px;">
                                            <strong class="code-box"><?= htmlspecialchars($k['key']) ?></strong>
                                            <button type="button" class="btn btn-sm" style="padding: 4px 7px; background: rgba(255,255,255,0.06); color: var(--text-muted); border-radius: 5px;" title="Sao chép key" onclick="navigator.clipboard.writeText('<?= addslashes($k['key']) ?>'); const orig = this.innerHTML; this.innerHTML='<i class=\'fa-solid fa-check\' style=\'color: #34d399;\'></i>'; setTimeout(() => this.innerHTML = orig, 1500);">
                                                <i class="fa-regular fa-copy"></i>
                                            </button>
                                        </div>
                                    </td>
                                    <td>
                                        <strong style="color: #38bdf8;">
                                            <?= formatDurationLabel($k['duration'] ?? ($k['days'] ?? 30)) ?>
                                        </strong>
                                        <div style="margin-top: 4px; font-size: 11.5px; font-weight: 700; color: <?= $expInfo['state'] === 'running' ? '#34d399' : ($expInfo['state'] === 'expired' || $expInfo['state'] === 'revoked' ? '#f87171' : ($expInfo['state'] === 'permanent' ? '#c084fc' : '#fbbf24')) ?>;">
                                            <?= htmlspecialchars($expInfo['label']) ?>
                                        </div>
                                        <?php if (!empty($expInfo['detail'])): ?>
                                            <div style="font-size: 10.5px; color: var(--text-muted); margin-top: 2px;">
                                                <?= htmlspecialchars($expInfo['detail']) ?>
                                            </div>
                                        <?php endif; ?>
                                        <?php if ($expInfo['state'] !== 'permanent' && $expInfo['state'] !== 'revoked'): ?>
                                            <form method="POST" style="display: inline-flex; align-items: center; gap: 4px; margin-top: 7px;" title="Cộng thêm giờ cho key lẻ này">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="extend_key_hours">
                                                <input type="hidden" name="return_tab" value="keysTab">
                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                <input type="number" name="add_hours" value="1" min="0.1" max="8760" step="any" class="form-input" style="width: 58px; height: 26px; padding: 2px 6px; font-size: 11px; text-align: center;">
                                                <button type="submit" class="btn btn-success btn-sm" style="padding: 3px 8px; font-size: 10.5px;">
                                                    <i class="fa-solid fa-plus"></i> Giờ
                                                </button>
                                            </form>
                                        <?php endif; ?>
                                    </td>
                                    <td>
                                        <span class="badge badge-vip"><?= strtoupper($k['role'] ?? 'VIP') ?></span>
                                    </td>
                                    <td>
                                        <?php if ($maxDev === 0): ?>
                                            <span class="badge" style="background: rgba(168,85,247,0.2); color:#c084fc;">
                                                <i class="fa-solid fa-infinity"></i> Vô hạn (<?= $devCount ?> máy)
                                            </span>
                                        <?php elseif ($devCount === 0): ?>
                                            <span class="badge badge-active"><i class="fa-solid fa-sparkles"></i> Chưa dùng (0/<?= $maxDev ?>)</span>
                                        <?php elseif ($devCount < $maxDev): ?>
                                            <span class="badge" style="background: rgba(6,182,212,0.15); color:#22d3ee;">
                                                <i class="fa-solid fa-mobile-screen"></i> Đang dùng (<?= $devCount ?>/<?= $maxDev ?>)
                                            </span>
                                        <?php else: ?>
                                            <span class="badge" style="background: rgba(239,68,68,0.2); color:#f87171;">
                                                <i class="fa-solid fa-lock"></i> Đã đủ (<?= $devCount ?>/<?= $maxDev ?>)
                                            </span>
                                        <?php endif; ?>

                                        <!-- Điều chỉnh số thiết bị tối đa trực tiếp -->
                                        <div style="margin-top: 8px;">
                                            <form method="POST" style="display:inline-flex; align-items:center; gap: 4px;" title="Đổi giới hạn thiết bị cho key này">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="update_key_max_devices">
                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                <select name="max_devices" class="form-select" style="padding: 3px 6px; font-size: 11px; width: auto; height: 26px;">
                                                    <option value="1" <?= $maxDev === 1 ? 'selected' : '' ?>>1 máy</option>
                                                    <option value="2" <?= $maxDev === 2 ? 'selected' : '' ?>>2 máy</option>
                                                    <option value="3" <?= $maxDev === 3 ? 'selected' : '' ?>>3 máy</option>
                                                    <option value="5" <?= $maxDev === 5 ? 'selected' : '' ?>>5 máy</option>
                                                    <option value="10" <?= $maxDev === 10 ? 'selected' : '' ?>>10 máy</option>
                                                    <option value="0" <?= $maxDev === 0 ? 'selected' : '' ?>>Vô hạn</option>
                                                </select>
                                                <button type="submit" class="btn btn-primary btn-sm" style="padding: 3px 7px; font-size: 10px;" title="Lưu số máy"><i class="fa-solid fa-floppy-disk"></i></button>
                                            </form>
                                        </div>
                                    </td>
                                    <td>
                                        <?php if (empty($k['devices'])): ?>
                                            <span style="color:#64748b; font-size: 12px;"><i class="fa-solid fa-circle-minus"></i> Chưa có máy nào</span>
                                        <?php else: ?>
                                            <div style="display: flex; flex-direction: column; gap: 6px; max-width: 265px; min-width: 0;">
                                                <?php foreach ($k['devices'] as $d):
                                                    $devHwid = trim((string)($d['hwid'] ?? ''));
                                                    $banInfo = $bannedHwidMap[strtolower($devHwid)] ?? null;
                                                ?>
                                                    <div style="background: <?= $banInfo ? 'rgba(239,68,68,0.1)' : 'rgba(255,255,255,0.03)' ?>; border: 1px solid <?= $banInfo ? 'rgba(239,68,68,0.45)' : 'rgba(255,255,255,0.08)' ?>; border-radius: 6px; padding: 6px 8px; display: flex; justify-content: space-between; align-items: center; gap: 6px; min-width: 0;">
                                                        <div style="overflow: hidden; flex: 1; min-width: 0;">
                                                            <div style="font-family: monospace; font-size: 11px; color: <?= $banInfo ? '#f87171' : '#38bdf8' ?>; text-overflow: ellipsis; overflow: hidden; white-space: nowrap;" title="<?= htmlspecialchars($devHwid) ?>">
                                                                <i class="fa-solid fa-mobile-screen-button"></i> <?= htmlspecialchars($devHwid) ?>
                                                                <?php if ($banInfo): ?>
                                                                    <span class="badge badge-blocked" style="font-size:9px;padding:2px 6px;margin-left:4px;">ĐÃ BAN</span>
                                                                <?php endif; ?>
                                                            </div>
                                                            <div style="font-size: 10px; color: var(--text-muted); margin-top: 2px;">
                                                                Kích hoạt: <?= htmlspecialchars($d['activated_at'] ?? 'N/A') ?>
                                                                <?php if ($banInfo && !empty($banInfo['reason'])): ?>
                                                                    · Lý do: <?= htmlspecialchars($banInfo['reason']) ?>
                                                                <?php endif; ?>
                                                            </div>
                                                        </div>
                                                        <div style="display:flex;gap:4px;flex-shrink:0;align-items:center;">
                                                            <?php if ($banInfo): ?>
                                                                <form method="POST" style="margin: 0;" onsubmit="return confirm('Gỡ Ban cho thiết bị HWID này?');">
                                                                    <?= csrfField() ?>
                                                                    <input type="hidden" name="action" value="unban_device">
                                                                    <input type="hidden" name="return_tab" value="keysTab">
                                                                    <input type="hidden" name="hwid" value="<?= htmlspecialchars($devHwid) ?>">
                                                                    <button type="submit" class="btn btn-primary btn-sm" style="padding: 3px 6px; font-size: 10px;" title="Gỡ Ban HWID này"><i class="fa-solid fa-unlock"></i> Gỡ Ban</button>
                                                                </form>
                                                            <?php else: ?>
                                                                <form method="POST" style="margin: 0;" onsubmit="return promptBanReason(this, '<?= htmlspecialchars($devHwid, ENT_QUOTES) ?>');">
                                                                    <?= csrfField() ?>
                                                                    <input type="hidden" name="action" value="ban_device">
                                                                    <input type="hidden" name="return_tab" value="keysTab">
                                                                    <input type="hidden" name="hwid" value="<?= htmlspecialchars($devHwid) ?>">
                                                                    <input type="hidden" name="source_key" value="<?= htmlspecialchars($k['key']) ?>">
                                                                    <input type="hidden" name="reason" value="">
                                                                    <button type="submit" class="btn btn-sm" style="padding: 3px 6px; font-size: 10px; background: rgba(245,158,11,0.18); color: #fbbf24; border: 1px solid rgba(245,158,11,0.35);" title="Ban vĩnh viễn thiết bị theo HWID này"><i class="fa-solid fa-ban"></i> Ban</button>
                                                                </form>
                                                            <?php endif; ?>
                                                            <form method="POST" style="margin: 0;" onsubmit="return confirm('Ngắt kết nối thiết bị này? Máy này sẽ không còn quyền dùng key.');">
                                                                <?= csrfField() ?>
                                                                <input type="hidden" name="action" value="remove_key_device">
                                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                                <input type="hidden" name="hwid" value="<?= htmlspecialchars($devHwid) ?>">
                                                                <button type="submit" class="btn btn-danger btn-sm" style="padding: 3px 6px; font-size: 10px;" title="Xóa thiết bị này (Kick máy)"><i class="fa-solid fa-xmark"></i> Xóa</button>
                                                            </form>
                                                        </div>
                                                    </div>
                                                <?php endforeach; ?>
                                            </div>
                                        <?php endif; ?>
                                    </td>
                                    <td style="font-size: 11px; color: var(--text-muted); white-space: nowrap;">
                                        <?php $createdTs = !empty($k['created_at']) ? strtotime((string)$k['created_at']) : false; ?>
                                        <?php if ($createdTs !== false): ?>
                                            <div><?= date('d/m/Y', $createdTs) ?></div>
                                            <div style="font-size: 10.5px; color: #64748b;"><?= date('H:i:s', $createdTs) ?></div>
                                        <?php else: ?>
                                            <?= htmlspecialchars($k['created_at'] ?? 'N/A') ?>
                                        <?php endif; ?>
                                    </td>
                                    <td style="white-space: nowrap; text-align: right;">
                                        <div style="display: inline-flex; align-items: center; gap: 4px; flex-wrap: nowrap;">
                                            <?php $isKeyRevoked = in_array(strtolower((string)($k['status'] ?? 'active')), ['revoked', 'banned', 'disabled'], true); ?>
                                            <form method="POST" style="margin: 0;">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="toggle_key_status">
                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                <button type="submit" class="btn btn-sm <?= $isKeyRevoked ? 'btn-primary' : 'btn-danger' ?>" style="padding: 5px 8px;" title="<?= $isKeyRevoked ? 'Mở khóa Key' : 'Khóa/Thu hồi Key' ?>">
                                                    <i class="fa-solid <?= $isKeyRevoked ? 'fa-unlock' : 'fa-ban' ?>"></i>
                                                </button>
                                            </form>
                                            <form method="POST" style="margin: 0;" onsubmit="return confirm('Reset mã key <?= htmlspecialchars($k['key']) ?>? Toàn bộ thiết bị đã liên kết sẽ bị xóa và thời hạn sẽ được làm mới.');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="reset_key">
                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                <button type="submit" class="btn btn-warning btn-sm" style="padding: 5px 8px;" title="Reset Key (xóa máy & làm mới)"><i class="fa-solid fa-arrows-rotate"></i> Reset</button>
                                            </form>
                                            <form method="POST" style="margin: 0;" onsubmit="return confirm('Xóa vĩnh viễn key này?');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="delete_key">
                                                <input type="hidden" name="key" value="<?= htmlspecialchars($k['key']) ?>">
                                                <button type="submit" class="btn btn-danger btn-sm" style="padding: 5px 8px;" title="Xóa key"><i class="fa-solid fa-trash"></i></button>
                                            </form>
                                        </div>
                                    </td>
                                </tr>
                            <?php endforeach; endif; ?>
                            <tr id="noKeyMatchRow" style="display: none;">
                                <td colspan="7" style="text-align: center; color: var(--text-muted); padding: 32px;">
                                    <i class="fa-solid fa-magnifying-glass" style="font-size: 20px; margin-bottom: 8px; display: block; color: #64748b;"></i>
                                    Không tìm thấy mã key nào phù hợp với điều kiện tìm kiếm.
                                </td>
                            </tr>
                        </tbody>
                    </table>
                </div>
            </div>
        </div>

        <!-- TAB SECURITY: KILL-SWITCH, FORCE UPDATE & BUILD MANIFESTS -->
        <div id="securityTab" class="tab-pane" style="display: none;">
            <div class="content-card" style="border: 1px solid <?= $isServerOpenGlobal ? 'rgba(16,185,129,0.35)' : 'rgba(239,68,68,0.55)' ?>;">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-power-off"></i> Công Tắc Đóng/Mở Server & Ép Cập Nhật (Toàn Hệ Thống)</span>
                    <span class="badge <?= $isServerOpenGlobal ? 'badge-active' : 'badge-blocked' ?>">
                        <?= $isServerOpenGlobal ? 'SERVER ĐANG MỞ' : 'SERVER ĐANG ĐÓNG KHẨN CẤP' ?>
                    </span>
                </div>
                <form method="POST">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="update_security_policy">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Trạng Thái Server (Kill-Switch)</label>
                            <label style="display:flex;align-items:center;gap:10px;padding:10px 14px;background:var(--bg-input);border-radius:var(--radius-md);border:1px solid rgba(255,255,255,0.1);cursor:pointer;">
                                <input type="checkbox" name="server_open" value="1" <?= $isServerOpenGlobal ? 'checked' : '' ?>>
                                <strong>Mở Server cho phép xác thực & cấp khóa phiên</strong>
                            </label>
                        </div>
                        <div>
                            <label class="form-label">Ép Cập Nhật (Force Update)</label>
                            <label style="display:flex;align-items:center;gap:10px;padding:10px 14px;background:var(--bg-input);border-radius:var(--radius-md);border:1px solid rgba(255,255,255,0.1);cursor:pointer;">
                                <input type="checkbox" name="force_update" value="1" <?= !empty($settings['force_update']) ? 'checked' : '' ?>>
                                <strong>Chặn các bản cũ hơn bản mới nhất (Latest Version)</strong>
                            </label>
                        </div>
                        <div>
                            <label class="form-label">Kiểm Tra Chữ Ký Binary</label>
                            <label style="display:flex;align-items:center;gap:10px;padding:10px 14px;background:var(--bg-input);border-radius:var(--radius-md);border:1px solid rgba(255,255,255,0.1);cursor:pointer;">
                                <input type="checkbox" name="enforce_binary_hash" value="1" <?= !empty($settings['enforce_binary_hash']) ? 'checked' : '' ?>>
                                <strong>Từ chối App nếu sai SHA-256 __TEXT (Anti-Patch)</strong>
                            </label>
                        </div>
                    </div>

                    <div class="form-row">
                        <div>
                            <label class="form-label">Phiên bản Tối Thiểu (min_required_version)</label>
                            <input type="text" name="min_required_version" class="form-input" value="<?= htmlspecialchars($settings['min_required_version'] ?? '2.1.0') ?>" placeholder="2.1.0">
                        </div>
                        <div>
                            <label class="form-label">Phiên bản Mới Nhất (latest_version)</label>
                            <input type="text" name="latest_version" class="form-input" value="<?= htmlspecialchars($settings['latest_version'] ?? '2.1.0') ?>" placeholder="2.1.0">
                        </div>
                        <div>
                            <label class="form-label">Link Tải Bản Mới (download_url)</label>
                            <input type="url" name="download_url" class="form-input" value="<?= htmlspecialchars($settings['download_url'] ?? '') ?>" placeholder="https://zypherle.shop/download">
                        </div>
                    </div>

                    <div class="form-row">
                        <div>
                            <label class="form-label">Thông báo khi ĐÓNG Server</label>
                            <input type="text" name="server_closed_message" class="form-input" value="<?= htmlspecialchars($settings['server_closed_message'] ?? '') ?>">
                        </div>
                        <div>
                            <label class="form-label">Thông báo khi ÉP CẬP NHẬT</label>
                            <input type="text" name="update_message" class="form-input" value="<?= htmlspecialchars($settings['update_message'] ?? '') ?>">
                        </div>
                    </div>
                    <button type="submit" class="btn btn-primary"><i class="fa-solid fa-shield-check"></i> Lưu Chính Sách Kill-Switch & Update</button>
                </form>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-cubes"></i> Chính Sách Riêng Theo Từng Gói App (Package ID)</span>
                </div>
                <form method="POST" style="margin-bottom: 18px;">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="upsert_package_policy">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Package / Bundle ID</label>
                            <input type="text" name="package_id" class="form-input" value="com.apple.mobile.MobileHouseArrest" required>
                        </div>
                        <div>
                            <label class="form-label">Min Version</label>
                            <input type="text" name="pkg_min_version" class="form-input" placeholder="2.1.0">
                        </div>
                        <div>
                            <label class="form-label">Latest Version</label>
                            <input type="text" name="pkg_latest_version" class="form-input" placeholder="2.1.0">
                        </div>
                        <div>
                            <label class="form-label">Download URL</label>
                            <input type="url" name="pkg_download_url" class="form-input" placeholder="https://...">
                        </div>
                    </div>
                    <div class="form-row">
                        <div>
                            <label class="form-label">Thông báo đóng gói riêng</label>
                            <input type="text" name="pkg_closed_message" class="form-input" placeholder="Gói này đang tạm đóng...">
                        </div>
                        <div>
                            <label class="form-label">Thông báo cập nhật gói</label>
                            <input type="text" name="pkg_update_message" class="form-input" placeholder="Vui lòng cập nhật gói...">
                        </div>
                        <div style="display:flex;flex-direction:column;justify-content:center;gap:6px;">
                            <label><input type="checkbox" name="pkg_server_open" value="1" checked> Mở gói này</label>
                            <label><input type="checkbox" name="pkg_force_update" value="1"> Ép update gói</label>
                            <label><input type="checkbox" name="pkg_enforce_hash" value="1"> Siết Binary Hash</label>
                        </div>
                    </div>
                    <button type="submit" class="btn btn-primary btn-sm"><i class="fa-solid fa-floppy-disk"></i> Lưu Chính Sách Gói</button>
                </form>

                <?php if (!empty($settings['packages'])): ?>
                    <div class="table-responsive">
                        <table>
                            <thead><tr><th>PACKAGE ID</th><th>SERVER</th><th>MIN / LATEST</th><th>HASH</th><th>THAO TÁC</th></tr></thead>
                            <tbody>
                                <?php foreach ($settings['packages'] as $pkgKey => $pkgCfg): ?>
                                    <tr>
                                        <td><span class="code-box"><?= htmlspecialchars($pkgKey) ?></span></td>
                                        <td><?= !empty($pkgCfg['server_open']) ? '<span class="badge badge-active">MỞ</span>' : '<span class="badge badge-blocked">ĐÓNG</span>' ?></td>
                                        <td><?= htmlspecialchars(($pkgCfg['min_required_version'] ?: '-') . ' / ' . ($pkgCfg['latest_version'] ?: '-')) ?></td>
                                        <td><?= !empty($pkgCfg['enforce_binary_hash']) ? 'Strict' : 'Auto' ?></td>
                                        <td>
                                            <form method="POST" style="display:inline;">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="delete_package_policy">
                                                <input type="hidden" name="package_id" value="<?= htmlspecialchars($pkgKey) ?>">
                                                <button type="submit" class="btn btn-danger btn-sm"><i class="fa-solid fa-trash"></i></button>
                                            </form>
                                        </td>
                                    </tr>
                                <?php endforeach; ?>
                            </tbody>
                        </table>
                    </div>
                <?php endif; ?>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-cloud-arrow-up"></i> Cập Nhật & Phát Hành File Mod Online (.3105 OTA)</span>
                </div>
                <p style="font-size:13px;color:var(--text-muted);margin:0 0 14px 0;">
                    Upload file <code>.3105</code> lên ServerKey — ứng dụng <strong>Ben App Vip</strong> trên iOS sẽ tự động tải về và hiện trong danh sách mod (nếu tích <strong>Tự động áp dụng</strong>, app sẽ tự áp dụng luôn khi đồng bộ).
                </p>
                <form method="POST" enctype="multipart/form-data" style="margin-bottom:18px;padding:14px;background:rgba(255,255,255,0.025);border:1px solid rgba(255,255,255,0.08);border-radius:var(--radius-md);">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="upload_remote_patch">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Chọn File .3105</label>
                            <input type="file" name="patch_file" accept=".3105" class="form-input" required>
                        </div>
                        <div>
                            <label class="form-label">Tên Hiển Thị Trên App</label>
                            <input type="text" name="display_name" class="form-input" placeholder="VD: AIM HEAD VIP V2 (để trống lấy tên file)">
                        </div>
                    </div>
                    <div class="form-row">
                        <div>
                            <label class="form-label">Game Đích</label>
                            <select name="game_category" class="form-input">
                                <option value="ffvn">FFVN (Free Fire VN)</option>
                                <option value="ffth">FFTH (Free Fire Thường)</option>
                                <option value="ffmax">FFMAX (Free Fire MAX)</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Nhóm Tính Năng</label>
                            <select name="category" class="form-input">
                                <option value="aim">AIM</option>
                                <option value="esp">ESP</option>
                                <option value="modskin">MODSKIN</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Tác Giả</label>
                            <input type="text" name="author" class="form-input" value="BEN APP VIP">
                        </div>
                    </div>
                    <div class="form-row">
                        <div>
                            <label class="form-label">Cập Nhật Đè File Cũ (Nếu Có)</label>
                            <select name="replace_id" class="form-input">
                                <option value="">+ Thêm mới hoàn toàn</option>
                                <?php foreach ($allRemotePatches as $rp): ?>
                                    <option value="<?= htmlspecialchars($rp['id']) ?>">
                                        Cập nhật: <?= htmlspecialchars($rp['display_name']) ?> (<?= strtoupper($rp['game_category'] ?? 'ffvn') ?> · v<?= intval($rp['version'] ?? 1) ?>)
                                    </option>
                                <?php endforeach; ?>
                            </select>
                        </div>
                        <div style="display:flex;gap:18px;align-items:center;padding-top:22px;flex-wrap:wrap;">
                            <label style="display:inline-flex;align-items:center;gap:6px;font-size:13px;cursor:pointer;">
                                <input type="checkbox" name="enabled" value="1" checked> Bật trên app
                            </label>
                            <label style="display:inline-flex;align-items:center;gap:6px;font-size:13px;cursor:pointer;">
                                <input type="checkbox" name="auto_apply" value="1" checked> Tự động áp dụng ngay trên app
                            </label>
                        </div>
                    </div>
                    <button type="submit" class="btn btn-primary btn-sm" style="margin-top:6px;">
                        <i class="fa-solid fa-upload"></i> Upload & Phát Hành File .3105
                    </button>
                </form>

                <?php if (!empty($allRemotePatches)): ?>
                    <div class="table-responsive">
                        <table class="preset-mobile-table">
                            <thead>
                                <tr>
                                    <th>TÊN MOD / FILE</th>
                                    <th>GAME / NHÓM</th>
                                    <th>PHIÊN BẢN</th>
                                    <th>TRẠNG THÁI</th>
                                    <th>TỰ ĐỘNG ÁP DỤNG</th>
                                    <th>THAO TÁC</th>
                                </tr>
                            </thead>
                            <tbody>
                                <?php foreach ($allRemotePatches as $rp): ?>
                                    <tr>
                                        <td>
                                            <strong><?= htmlspecialchars($rp['display_name']) ?></strong>
                                            <div style="font-size:11px;color:var(--text-muted);">
                                                <?= htmlspecialchars($rp['file_name']) ?> · <?= round(intval($rp['size'] ?? 0) / 1024, 1) ?> KB
                                            </div>
                                        </td>
                                        <td>
                                            <span class="badge"><?= strtoupper(htmlspecialchars($rp['game_category'] ?? 'ffvn')) ?></span>
                                            <span class="badge"><?= strtoupper(htmlspecialchars($rp['category'] ?? 'aim')) ?></span>
                                        </td>
                                        <td><code>v<?= intval($rp['version'] ?? 1) ?></code></td>
                                        <td>
                                            <?= !empty($rp['enabled'])
                                                ? '<span class="badge badge-active">Đang phát hành</span>'
                                                : '<span class="badge badge-blocked">Đang ẩn</span>' ?>
                                        </td>
                                        <td data-label="Tự động áp dụng">
                                            <form method="POST" style="display:inline;">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="toggle_remote_patch_auto">
                                                <input type="hidden" name="patch_id" value="<?= htmlspecialchars($rp['id']) ?>">
                                                <button type="submit" class="btn btn-sm <?= !empty($rp['auto_apply']) ? 'btn-success' : '' ?>">
                                                    <?= !empty($rp['auto_apply']) ? 'BẬT (Auto Apply)' : 'TẮT (Thủ công)' ?>
                                                </button>
                                            </form>
                                        </td>
                                        <td data-label="Thao tác" style="white-space:nowrap;">
                                            <form method="POST" style="display:inline;">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="toggle_remote_patch">
                                                <input type="hidden" name="patch_id" value="<?= htmlspecialchars($rp['id']) ?>">
                                                <button type="submit" class="btn btn-sm"><?= !empty($rp['enabled']) ? 'Ẩn' : 'Bật' ?></button>
                                            </form>
                                            <form method="POST" style="display:inline;" onsubmit="return confirm('Xóa file này khỏi ServerKey?');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="delete_remote_patch">
                                                <input type="hidden" name="patch_id" value="<?= htmlspecialchars($rp['id']) ?>">
                                                <button type="submit" class="btn btn-danger btn-sm"><i class="fa-solid fa-trash"></i></button>
                                            </form>
                                        </td>
                                    </tr>
                                <?php endforeach; ?>
                            </tbody>
                        </table>
                    </div>
                <?php endif; ?>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-sliders"></i> Trạng Thái File Mod (.3105) — Đang Ổn Định / Bảo Trì</span>
                </div>
                <p style="font-size:13px;color:var(--text-muted);margin:0 0 14px 0;">
                    Chỉnh file nào còn dùng được để <strong>Đang ổn định</strong>, file nào lỗi/đang sửa chọn <strong>Bảo trì</strong>. File đặt Bảo trì sẽ tự khóa trên app iOS và không được cấp khóa giải mã từ server.
                </p>
                <?php
                $presetGroupMeta = [
                    'ffvn' => ['title' => 'FFVN', 'icon' => 'fa-gamepad', 'color' => '#a855f7'],
                    'ffth' => ['title' => 'FFTH', 'icon' => 'fa-earth-asia', 'color' => '#06b6d4'],
                    'ffm'  => ['title' => 'FFM',  'icon' => 'fa-bolt', 'color' => '#10b981'],
                ];
                $groupedPresets = ['ffvn' => [], 'ffth' => [], 'ffm' => []];
                $groupedMaintCounts = ['ffvn' => 0, 'ffth' => 0, 'ffm' => 0];
                foreach ($presetPoliciesView as $pItem) {
                    $fnLower = strtolower((string)$pItem['file_name']);
                    if (str_contains($fnLower, 'ff_thuong') || str_contains($fnLower, 'ffth')) {
                        $gKey = 'ffth';
                    } elseif (str_contains($fnLower, 'ff_max') || str_contains($fnLower, 'ffmax')) {
                        $gKey = 'ffm';
                    } else {
                        $gKey = 'ffvn';
                    }
                    $groupedPresets[$gKey][] = $pItem;
                    if (($pItem['status'] ?? 'stable') === 'maintenance') {
                        $groupedMaintCounts[$gKey]++;
                    }
                }
                ?>
                <form method="POST" id="bundledRemoveToggleForm" style="display:none;">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="toggle_bundled_removed">
                    <input type="hidden" name="file_name" id="bundledRemoveFileNameInput" value="">
                </form>
                <form method="POST" id="bundledBulkForm" style="display:none;">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="bulk_bundled_removed">
                    <input type="hidden" name="bulk_mode" id="bundledBulkModeInput" value="">
                    <input type="hidden" name="bulk_category" id="bundledBulkCatInput" value="">
                </form>
                <div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;justify-content:space-between;margin-bottom:12px;padding:10px 12px;background:rgba(239,68,68,0.06);border:1px solid rgba(239,68,68,0.2);border-radius:var(--radius-md);">
                    <div style="font-size:12px;color:#cbd5e1;">
                        <i class="fa-solid fa-trash-can" style="color:#f87171;"></i>
                        <strong>Quản lý xóa file cũ khỏi app:</strong>
                        Đang ẩn/xóa <strong style="color:#f87171;"><?= count($removedBundledList) ?></strong> / <?= count($presetPoliciesView) ?> file tích hợp sẵn. File bị xóa sẽ tự mất khỏi app khi đồng bộ.
                    </div>
                    <div style="display:flex;gap:6px;flex-wrap:wrap;">
                        <button type="button" class="btn btn-danger btn-sm" onclick="submitBulkBundled('remove', true)">
                            <i class="fa-solid fa-trash"></i> Xóa hết mục này khỏi app
                        </button>
                        <button type="button" class="btn btn-danger btn-sm" onclick="submitBulkBundled('remove', false)">
                            <i class="fa-solid fa-broom"></i> Xóa hết tất cả file cũ
                        </button>
                        <?php if (!empty($removedBundledList)): ?>
                            <button type="button" class="btn btn-success btn-sm" onclick="submitBulkBundled('restore', true)">
                                <i class="fa-solid fa-rotate-left"></i> Khôi phục mục này
                            </button>
                            <button type="button" class="btn btn-success btn-sm" onclick="submitBulkBundled('restore', false)">
                                <i class="fa-solid fa-arrows-rotate"></i> Khôi phục tất cả
                            </button>
                        <?php endif; ?>
                    </div>
                </div>
                <form method="POST" id="presetPoliciesForm">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="save_preset_policies">
                    <div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center;justify-content:space-between;margin-bottom:14px;padding:10px;background:rgba(255,255,255,0.025);border:1px solid rgba(255,255,255,0.08);border-radius:var(--radius-md);">
                        <div style="display:flex;gap:8px;flex-wrap:wrap;">
                            <?php foreach ($presetGroupMeta as $gKey => $gMeta):
                                $gTotal = count($groupedPresets[$gKey]);
                                $gMaint = $groupedMaintCounts[$gKey];
                            ?>
                                <button type="button"
                                    class="btn btn-sm preset-cat-btn<?= $gKey === 'ffvn' ? ' active' : '' ?>"
                                    data-preset-cat="<?= $gKey ?>"
                                    onclick="switchPresetCategory('<?= $gKey ?>', this)"
                                    style="<?= $gKey === 'ffvn' ? 'background:var(--primary);color:#fff;' : 'background:rgba(255,255,255,0.06);color:#cbd5e1;' ?>padding:7px 14px;">
                                    <i class="fa-solid <?= $gMeta['icon'] ?>"></i>
                                    <strong><?= $gMeta['title'] ?></strong>
                                    <span style="opacity:0.8;font-size:11px;">(<?= $gTotal ?>)</span>
                                    <?php if ($gMaint > 0): ?>
                                        <span class="badge badge-blocked" style="font-size:10px;padding:2px 6px;margin-left:2px;"><?= $gMaint ?> bảo trì</span>
                                    <?php endif; ?>
                                </button>
                            <?php endforeach; ?>
                        </div>
                        <div style="display:flex;gap:6px;flex-wrap:wrap;">
                            <button type="button" class="btn btn-success btn-sm" onclick="bulkSetActivePresetCategory('stable')" title="Đặt toàn bộ file trong danh mục đang xem sang Đang ổn định">
                                <i class="fa-solid fa-check"></i> Ổn định hết mục này
                            </button>
                            <button type="button" class="btn btn-danger btn-sm" onclick="bulkSetActivePresetCategory('maintenance')" title="Đặt toàn bộ file trong danh mục đang xem sang Bảo trì">
                                <i class="fa-solid fa-wrench"></i> Bảo trì hết mục này
                            </button>
                        </div>
                    </div>
                    <div style="display:flex;gap:6px;flex-wrap:wrap;align-items:center;margin-bottom:12px;">
                        <button type="button" class="btn btn-sm preset-feat-btn active" data-feat="all" onclick="switchPresetFeature('all', this)" style="background:rgba(147,51,234,0.35);color:#fff;border:1px solid rgba(168,85,247,0.5);">Tất cả</button>
                        <button type="button" class="btn btn-sm preset-feat-btn" data-feat="aim" onclick="switchPresetFeature('aim', this)" style="background:rgba(255,255,255,0.06);color:#cbd5e1;">AIM</button>
                        <button type="button" class="btn btn-sm preset-feat-btn" data-feat="esp" onclick="switchPresetFeature('esp', this)" style="background:rgba(255,255,255,0.06);color:#cbd5e1;">ESP</button>
                        <button type="button" class="btn btn-sm preset-feat-btn" data-feat="modskin" onclick="switchPresetFeature('modskin', this)" style="background:rgba(255,255,255,0.06);color:#cbd5e1;">MODSKIN</button>
                    </div>

                    <?php foreach ($presetGroupMeta as $gKey => $gMeta): ?>
                        <div id="presetPane_<?= $gKey ?>" class="preset-cat-pane" style="display: <?= $gKey === 'ffvn' ? 'block' : 'none' ?>;">
                            <div class="table-responsive">
                                <table class="preset-mobile-table">
                                    <thead>
                                        <tr>
                                            <th>TÊN MOD / FILE (<?= $gMeta['title'] ?>)</th>
                                            <th>TRẠNG THÁI</th>
                                            <th>CHẾ ĐỘ HOẠT ĐỘNG</th>
                                            <th>THÔNG BÁO BẢO TRÌ (HIỆN TRÊN APP)</th>
                                            <th>TRÊN APP</th>
                                        </tr>
                                    </thead>
                                    <tbody>
                                        <?php foreach ($groupedPresets[$gKey] as $pItem):
                                            $pFile = $pItem['file_name'];
                                            $pLabel = $pItem['label'];
                                            $isMaint = ($pItem['status'] === 'maintenance');
                                            $isRemovedFromApp = isset($removedBundledSet[$pFile]);
                                            $rawMsg = trim((string)(($settings['preset_policies'][$pFile]['message'] ?? '')));
                                            $pLower = strtolower($pFile . ' ' . $pLabel);
                                            if (str_contains($pLower, 'modskin')) {
                                                $pFeat = 'modskin';
                                            } elseif (str_contains($pLower, 'aim') || str_contains($pLower, 'check_r8') || str_contains($pLower, 'check r8')) {
                                                $pFeat = 'aim';
                                            } else {
                                                $pFeat = 'esp';
                                            }
                                        ?>
                                            <tr class="preset-item-row" data-feat="<?= $pFeat ?>" style="<?= $isRemovedFromApp ? 'opacity:0.58;' : '' ?>">
                                                <td>
                                                    <strong><?= htmlspecialchars($pLabel) ?></strong>
                                                    <div style="font-size:11px;color:var(--text-muted);"><?= htmlspecialchars($pFile) ?></div>
                                                </td>
                                                <td>
                                                    <?= $isMaint
                                                        ? '<span class="badge badge-blocked">Đang bảo trì</span>'
                                                        : '<span class="badge badge-active">Đang ổn định</span>' ?>
                                                </td>
                                                <td data-label="Chế độ hoạt động">
                                                    <select name="preset_status[<?= htmlspecialchars($pFile) ?>]" class="form-input preset-status-select" style="min-width:165px;">
                                                        <option value="stable" <?= !$isMaint ? 'selected' : '' ?>>Đang ổn định</option>
                                                        <option value="maintenance" <?= $isMaint ? 'selected' : '' ?>>Bảo trì (Tạm khóa)</option>
                                                    </select>
                                                </td>
                                                <td data-label="Thông báo bảo trì">
                                                    <input type="text" name="preset_message[<?= htmlspecialchars($pFile) ?>]" class="form-input" value="<?= htmlspecialchars($rawMsg) ?>" placeholder="VD: Đang bảo trì cập nhật sau bản vá game...">
                                                </td>
                                                <td data-label="Thao tác trên app" style="white-space:nowrap;">
                                                    <?php if ($isRemovedFromApp): ?>
                                                        <span class="badge badge-blocked" style="margin-right:4px;">Đã xóa</span>
                                                        <button type="button" class="btn btn-success btn-sm" onclick="toggleBundledRemoved('<?= htmlspecialchars($pFile, ENT_QUOTES) ?>')">
                                                            <i class="fa-solid fa-rotate-left"></i> Khôi phục
                                                        </button>
                                                    <?php else: ?>
                                                        <button type="button" class="btn btn-danger btn-sm" onclick="toggleBundledRemoved('<?= htmlspecialchars($pFile, ENT_QUOTES) ?>', true)">
                                                            <i class="fa-solid fa-trash"></i> Xóa khỏi app
                                                        </button>
                                                    <?php endif; ?>
                                                </td>
                                            </tr>
                                        <?php endforeach; ?>
                                    </tbody>
                                </table>
                            </div>
                        </div>
                    <?php endforeach; ?>
                    <div style="margin-top:14px;">
                        <button type="submit" class="btn btn-primary btn-sm"><i class="fa-solid fa-floppy-disk"></i> Lưu Trạng Thái File Mod (Cả 3 Danh Mục)</button>
                    </div>
                </form>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-fingerprint"></i> Build Hash Manifests (SHA-256 __TEXT từ CI/GitHub Actions)</span>
                </div>
                <form method="POST" style="margin-bottom: 18px;">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="add_build_manifest">
                    <div class="form-row">
                        <div><label class="form-label">Package ID</label><input type="text" name="package_id" class="form-input" value="com.apple.mobile.MobileHouseArrest" required></div>
                        <div><label class="form-label">Version</label><input type="text" name="version" class="form-input" placeholder="2.1.0" required></div>
                        <div><label class="form-label">Build</label><input type="text" name="build" class="form-input" placeholder="9"></div>
                    </div>
                    <div class="form-row">
                        <div><label class="form-label">App __TEXT SHA-256 (64 hex)</label><input type="text" name="app_hash" class="form-input" required></div>
                        <div><label class="form-label">libsec_core __TEXT SHA-256 (64 hex)</label><input type="text" name="sec_hash" class="form-input" required></div>
                        <div><label class="form-label">Ghi chú</label><input type="text" name="note" class="form-input" placeholder="CI Release"></div>
                    </div>
                    <button type="submit" class="btn btn-primary btn-sm"><i class="fa-solid fa-plus"></i> Đăng Ký Build Hash</button>
                </form>

                <div class="table-responsive">
                    <table>
                        <thead><tr><th>PACKAGE / VER</th><th>APP HASH</th><th>SEC DYLIB HASH</th><th>TRẠNG THÁI</th><th>THAO TÁC</th></tr></thead>
                        <tbody>
                            <?php if (empty($allManifests)): ?>
                                <tr><td colspan="5" style="text-align:center;color:var(--text-muted);padding:20px;">Chưa có bản build CI nào được đăng ký.</td></tr>
                            <?php else: foreach ($allManifests as $mIdx => $m): ?>
                                <tr>
                                    <td>
                                        <strong><?= htmlspecialchars($m['version']) ?></strong> (<?= htmlspecialchars($m['build'] ?? '') ?>)
                                        <div style="font-size:11px;color:var(--text-muted);"><?= htmlspecialchars($m['package_id']) ?> · <?= htmlspecialchars($m['registered_at'] ?? '') ?></div>
                                    </td>
                                    <td><span class="code-box"><?= htmlspecialchars(substr($m['app_hash'], 0, 16)) ?>...</span></td>
                                    <td><span class="code-box"><?= htmlspecialchars(substr($m['sec_hash'], 0, 16)) ?>...</span></td>
                                    <td><?= empty($m['revoked']) ? '<span class="badge badge-active">Hợp lệ</span>' : '<span class="badge badge-blocked">Đã thu hồi</span>' ?></td>
                                    <td>
                                        <form method="POST" style="display:inline;">
                                            <?= csrfField() ?>
                                            <input type="hidden" name="action" value="toggle_manifest_revoke">
                                            <input type="hidden" name="manifest_idx" value="<?= $mIdx ?>">
                                            <button type="submit" class="btn btn-sm <?= empty($m['revoked']) ? 'btn-danger' : 'btn-primary' ?>"><?= empty($m['revoked']) ? 'Thu hồi' : 'Khôi phục' ?></button>
                                        </form>
                                        <form method="POST" style="display:inline;">
                                            <?= csrfField() ?>
                                            <input type="hidden" name="action" value="delete_manifest">
                                            <input type="hidden" name="manifest_idx" value="<?= $mIdx ?>">
                                            <button type="submit" class="btn btn-danger btn-sm"><i class="fa-solid fa-trash"></i></button>
                                        </form>
                                    </td>
                                </tr>
                            <?php endforeach; endif; ?>
                        </tbody>
                    </table>
                </div>
            </div>

            <div class="content-card" style="border: 1px solid rgba(239,68,68,0.35);">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-ban"></i> Danh Sách Thiết Bị Bị Ban Theo HWID (<?= count($bannedHwidMap) ?>)</span>
                </div>
                <form method="POST" style="margin-bottom: 18px;">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="ban_device">
                    <input type="hidden" name="return_tab" value="securityTab">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Mã HWID / Device Fingerprint cần Ban</label>
                            <input type="text" name="hwid" class="form-input" required placeholder="Nhập UUID hoặc SHA-256 HWID của máy...">
                        </div>
                        <div>
                            <label class="form-label">Lý do khóa (Hiển thị trên App)</label>
                            <input type="text" name="reason" class="form-input" placeholder="Ví dụ: Crack / Can thiệp hệ thống / Share Key">
                        </div>
                    </div>
                    <button type="submit" class="btn btn-danger btn-sm"><i class="fa-solid fa-ban"></i> Ban Thiết Bị Này</button>
                </form>

                <div class="table-responsive">
                    <table>
                        <thead><tr><th>HWID THIẾT BỊ</th><th>LÝ DO KHÓA</th><th>KEY LIÊN QUAN</th><th>NGƯỜI BAN / THỜI GIAN</th><th>THAO TÁC</th></tr></thead>
                        <tbody>
                            <?php if (empty($bannedHwidMap)): ?>
                                <tr><td colspan="5" style="text-align:center;color:var(--text-muted);padding:20px;">Chưa có thiết bị nào bị Ban.</td></tr>
                            <?php else: foreach ($bannedHwidMap as $bd): ?>
                                <tr>
                                    <td><span class="code-box" style="color:#f87171;border-color:rgba(239,68,68,0.4);"><?= htmlspecialchars((string)$bd['hwid']) ?></span></td>
                                    <td><?= htmlspecialchars((string)($bd['reason'] ?: 'Không ghi rõ')) ?></td>
                                    <td><?= !empty($bd['source_key']) ? '<span class="code-box">' . htmlspecialchars((string)$bd['source_key']) . '</span>' : '-' ?></td>
                                    <td style="font-size:11.5px;color:var(--text-muted);"><?= htmlspecialchars((string)($bd['banned_by'] ?? 'admin')) ?> · <?= htmlspecialchars((string)($bd['banned_at'] ?? '')) ?></td>
                                    <td>
                                        <form method="POST" style="display:inline;" onsubmit="return confirm('Gỡ Ban cho thiết bị này?');">
                                            <?= csrfField() ?>
                                            <input type="hidden" name="action" value="unban_device">
                                            <input type="hidden" name="return_tab" value="securityTab">
                                            <input type="hidden" name="hwid" value="<?= htmlspecialchars((string)$bd['hwid']) ?>">
                                            <button type="submit" class="btn btn-primary btn-sm"><i class="fa-solid fa-unlock"></i> Gỡ Ban</button>
                                        </form>
                                    </td>
                                </tr>
                            <?php endforeach; endif; ?>
                        </tbody>
                    </table>
                </div>
            </div>
        </div>

        <!-- TAB 2: USERS -->
        <div id="usersTab" class="tab-pane" style="display: none;">
            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-user-plus"></i> Thêm Tài Khoản Mới Trực Tiếp</span>
                </div>
                <form method="POST">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="add_user">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Tên tài khoản</label>
                            <input type="text" name="username" class="form-input" required placeholder="Tên đăng nhập">
                        </div>
                        <div>
                            <label class="form-label">Mật khẩu</label>
                            <input type="text" name="password" class="form-input" required placeholder="Mật khẩu">
                        </div>
                        <div>
                            <label class="form-label">Hạng thành viên</label>
                            <select name="role" class="form-select">
                                <option value="vip">VIP Member</option>
                                <option value="member">Thành Viên Thường</option>
                                <option value="admin">Quản Trị Viên (Admin)</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Thời hạn sử dụng</label>
                            <select name="duration" class="form-select" style="color: #22d3ee; font-weight: 700;">
                                <option value="1h">1 Giờ</option>
                                <option value="1d">1 Ngày</option>
                                <option value="7d">7 Ngày</option>
                                <option value="30d" selected>30 Ngày</option>
                                <option value="permanent">Vĩnh Viễn</option>
                            </select>
                        </div>
                    </div>
                    <button type="submit" class="btn btn-primary"><i class="fa-solid fa-plus"></i> Tạo Tài Khoản</button>
                </form>
            </div>

            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-table-list"></i> Danh Sách Tài Khoản (<?= count($filteredUsers) ?>)</span>
                    <form method="GET" style="display: flex; gap: 8px;">
                        <input type="text" name="q" class="form-input" style="width: 250px; padding: 7px 12px; font-size: 12.5px;" placeholder="Tìm username hoặc HWID..." value="<?= htmlspecialchars($_GET['q'] ?? '') ?>">
                        <button type="submit" class="btn btn-primary btn-sm"><i class="fa-solid fa-search"></i> Tìm</button>
                    </form>
                </div>
                <div style="font-size: 12px; color: #94a3b8; margin-bottom: 14px; background: rgba(6, 182, 212, 0.08); border: 1px solid rgba(6, 182, 212, 0.2); border-radius: 8px; padding: 9px 12px;">
                    <i class="fa-solid fa-shield-halved" style="color: #22d3ee;"></i> <strong>Chế độ 1 Tài Khoản = 1 Thiết Bị:</strong> Khi tài khoản đăng nhập lần đầu sẽ tự động khóa chặt vào HWID thiết bị đó. Mọi máy khác đăng nhập cùng tài khoản sẽ bị chặn ngay lập tức cho đến khi bạn bấm nút <strong>Reset HWID</strong> (<i class="fa-solid fa-arrows-rotate"></i>).
                </div>

                <div class="table-responsive">
                    <table>
                        <thead>
                            <tr>
                                <th>TÀI KHOẢN</th>
                                <th>VAI TRÒ</th>
                                <th>TRẠNG THÁI</th>
                                <th>THỜI GIAN CÒN LẠI (HIỆN TRONG APP)</th>
                                <th>THIẾT BỊ (HWID)</th>
                                <th>ĐĂNG NHẬP CUỐI</th>
                                <th>THAO TÁC</th>
                            </tr>
                        </thead>
                        <tbody>
                            <?php if (empty($filteredUsers)): ?>
                                <tr><td colspan="7" style="text-align: center; color: var(--text-muted); padding: 30px;">Chưa có tài khoản nào trong hệ thống.</td></tr>
                            <?php else: foreach ($filteredUsers as $u): ?>
                                <tr>
                                    <td>
                                        <strong style="color: #fff; font-size: 14px;"><?= htmlspecialchars($u['username']) ?></strong>
                                        <div style="font-size: 11px; color: var(--text-muted); margin-top: 2px;">Tạo: <?= htmlspecialchars($u['created_at'] ?? 'N/A') ?></div>
                                    </td>
                                    <td>
                                        <?php if (($u['role'] ?? '') === 'admin'): ?>
                                            <span class="badge" style="background: rgba(239,68,68,0.2); color: #f87171;">ADMIN</span>
                                        <?php elseif (($u['role'] ?? '') === 'vip'): ?>
                                            <span class="badge badge-vip">VIP</span>
                                        <?php else: ?>
                                            <span class="badge badge-member">MEMBER</span>
                                        <?php endif; ?>
                                    </td>
                                    <td>
                                        <?php if (!empty($u['is_active'])): ?>
                                            <span class="badge badge-active"><i class="fa-solid fa-check"></i> Hoạt động</span>
                                        <?php else: ?>
                                            <span class="badge badge-blocked"><i class="fa-solid fa-ban"></i> Đã khóa</span>
                                        <?php endif; ?>
                                    </td>
                                    <td>
                                        <div style="font-weight: 700; color: #34d399; font-size: 13.5px;">
                                            <i class="fa-solid fa-clock"></i> <?= formatRemainingTime($u['expiry_date'] ?? 'permanent') ?>
                                        </div>
                                        <div style="font-size: 11px; color: var(--text-muted); margin-top: 2px;">
                                            <?= empty($u['expiry_date']) || $u['expiry_date'] === 'permanent' ? 'Vĩnh viễn' : date('d/m/Y H:i', strtotime($u['expiry_date'])) ?>
                                        </div>
                                    </td>
                                    <td>
                                        <?php if (!empty($u['hwid'])):
                                            $uHwid = trim((string)$u['hwid']);
                                            $uBanned = !empty($bannedHwidMap[strtolower($uHwid)]);
                                            $uLabel = trim((string)($u['device_label'] ?? ''));
                                            $uOnline = !empty($u['active_session_token']);
                                        ?>
                                            <div style="display:flex;align-items:center;gap:6px;flex-wrap:wrap;">
                                                <span class="code-box" style="<?= $uBanned ? 'color:#f87171;border-color:rgba(239,68,68,0.45);' : '' ?>" title="<?= htmlspecialchars($uHwid) ?>"><?= htmlspecialchars(substr($uHwid, 0, 18)) ?><?= strlen($uHwid) > 18 ? '...' : '' ?></span>
                                                <?php if ($uOnline): ?>
                                                    <span class="badge badge-active" style="font-size:10px;padding:2px 6px;">Đang online</span>
                                                <?php endif; ?>
                                                <?php if ($uBanned): ?>
                                                    <form method="POST" style="display:inline;">
                                                        <?= csrfField() ?>
                                                        <input type="hidden" name="action" value="unban_device">
                                                        <input type="hidden" name="return_tab" value="usersTab">
                                                        <input type="hidden" name="hwid" value="<?= htmlspecialchars($uHwid) ?>">
                                                        <button type="submit" class="btn btn-primary btn-sm" style="padding:2px 6px;font-size:10px;">Gỡ Ban</button>
                                                    </form>
                                                <?php else: ?>
                                                    <form method="POST" style="display:inline;" onsubmit="return promptBanReason(this, '<?= htmlspecialchars($uHwid, ENT_QUOTES) ?>');">
                                                        <?= csrfField() ?>
                                                        <input type="hidden" name="action" value="ban_device">
                                                        <input type="hidden" name="return_tab" value="usersTab">
                                                        <input type="hidden" name="hwid" value="<?= htmlspecialchars($uHwid) ?>">
                                                        <input type="hidden" name="reason" value="">
                                                        <button type="submit" class="btn btn-danger btn-sm" style="padding:2px 6px;font-size:10px;"><i class="fa-solid fa-ban"></i> Ban</button>
                                                    </form>
                                                <?php endif; ?>
                                            </div>
                                            <?php if ($uLabel !== ''): ?>
                                                <div style="font-size: 11px; color: #94a3b8; margin-top: 3px;"><i class="fa-solid fa-desktop"></i> <?= htmlspecialchars($uLabel) ?></div>
                                            <?php endif; ?>
                                        <?php else: ?>
                                            <span style="color: #64748b; font-size: 11.5px;">(Chưa liên kết)</span>
                                        <?php endif; ?>
                                    </td>
                                    <td style="font-size: 11.5px; color: var(--text-muted);">
                                        <?= htmlspecialchars($u['last_login'] ?? 'Chưa đăng nhập') ?>
                                        <?php if (!empty($u['last_ip'])): ?>
                                            <div style="font-size: 10.5px; color: #64748b; margin-top: 2px;">IP: <?= htmlspecialchars((string)$u['last_ip']) ?></div>
                                        <?php endif; ?>
                                    </td>
                                    <td>
                                        <div style="display: flex; gap: 5px;">
                                            <!-- Khóa / Mở -->
                                            <form method="POST" style="display:inline;">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="toggle_status">
                                                <input type="hidden" name="username" value="<?= htmlspecialchars($u['username']) ?>">
                                                <button type="submit" class="btn btn-sm <?= empty($u['is_active']) ? 'btn-primary' : 'btn-danger' ?>" title="Đổi trạng thái Khóa/Mở">
                                                    <?= empty($u['is_active']) ? '<i class="fa-solid fa-unlock"></i>' : '<i class="fa-solid fa-lock"></i>' ?>
                                                </button>
                                            </form>

                                            <?php if (!empty($u['active_session_token'])): ?>
                                            <!-- Kick phiên đang online (giữ nguyên HWID) -->
                                            <form method="POST" style="display:inline;" onsubmit="return confirm('Đăng xuất phiên hiện tại của <?= htmlspecialchars($u['username']) ?>?');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="kick_user_session">
                                                <input type="hidden" name="username" value="<?= htmlspecialchars($u['username']) ?>">
                                                <button type="submit" class="btn btn-sm" style="background: rgba(245,158,11,0.18); color: #fbbf24;" title="Đăng xuất phiên hiện tại (giữ HWID)">
                                                    <i class="fa-solid fa-right-from-bracket"></i>
                                                </button>
                                            </form>
                                            <?php endif; ?>

                                            <!-- Reset HWID -->
                                            <form method="POST" style="display:inline;" onsubmit="return confirm('Reset HWID tài khoản <?= htmlspecialchars($u['username']) ?> để liên kết 1 thiết bị mới?');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="reset_hwid">
                                                <input type="hidden" name="username" value="<?= htmlspecialchars($u['username']) ?>">
                                                <button type="submit" class="btn btn-sm" style="background: rgba(6,182,212,0.15); color: #22d3ee;" title="Reset HWID (cho phép đổi sang 1 máy mới)">
                                                    <i class="fa-solid fa-arrows-rotate"></i>
                                                </button>
                                            </form>

                                            <!-- Xóa User -->
                                            <form method="POST" style="display:inline;" onsubmit="return confirm('Xóa vĩnh viễn tài khoản <?= htmlspecialchars($u['username']) ?>?');">
                                                <?= csrfField() ?>
                                                <input type="hidden" name="action" value="delete_user">
                                                <input type="hidden" name="username" value="<?= htmlspecialchars($u['username']) ?>">
                                                <button type="submit" class="btn btn-sm btn-danger" title="Xóa tài khoản">
                                                    <i class="fa-solid fa-trash"></i>
                                                </button>
                                            </form>
                                        </div>
                                    </td>
                                </tr>
                            <?php endforeach; endif; ?>
                        </tbody>
                    </table>
                </div>
            </div>
        </div>

        <!-- TAB 3: SETTINGS -->
        <div id="settingsTab" class="tab-pane" style="display: none;">
            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-gears"></i> Cấu Hình Cổng Đăng Ký & Bảo Mật</span>
                </div>
                <form method="POST">
                    <?= csrfField() ?>
                    <input type="hidden" name="action" value="update_settings">
                    <div class="form-row">
                        <div>
                            <label class="form-label">Tên Ứng Dụng</label>
                            <input type="text" name="app_name" class="form-input" value="<?= htmlspecialchars($settings['app_name']) ?>" required>
                        </div>
                        <div>
                            <label class="form-label">Tài Khoản Admin</label>
                            <input type="text" name="admin_user" class="form-input" value="<?= htmlspecialchars($settings['admin_user']) ?>" required>
                        </div>
                        <div>
                            <label class="form-label">Mật Khẩu Admin Mới <span style="font-weight:normal; color:var(--text-muted);">(Để trống nếu không đổi)</span></label>
                            <input type="password" name="admin_pass" class="form-input" placeholder="Nhập nếu muốn đổi">
                        </div>
                    </div>

                    <div class="form-row">
                        <div>
                            <label class="form-label">Thời hạn mặc định khi đăng ký tự do</label>
                            <select name="default_duration" class="form-select">
                                <option value="1h" <?= ($settings['default_duration'] ?? '') === '1h' ? 'selected' : '' ?>>1 Giờ</option>
                                <option value="1d" <?= ($settings['default_duration'] ?? '') === '1d' ? 'selected' : '' ?>>1 Ngày</option>
                                <option value="7d" <?= ($settings['default_duration'] ?? '') === '7d' ? 'selected' : '' ?>>7 Ngày</option>
                                <option value="30d" <?= ($settings['default_duration'] ?? '') === '30d' || empty($settings['default_duration']) ? 'selected' : '' ?>>30 Ngày</option>
                                <option value="permanent" <?= ($settings['default_duration'] ?? '') === 'permanent' ? 'selected' : '' ?>>Vĩnh Viễn</option>
                            </select>
                        </div>
                        <div>
                            <label class="form-label">Link Hỗ Trợ Telegram</label>
                            <input type="text" name="telegram_support" class="form-input" value="<?= htmlspecialchars($settings['telegram_support'] ?? '') ?>" placeholder="https://t.me/...">
                        </div>
                    </div>

                    <div style="margin: 20px 0; border-top: 1px solid rgba(255,255,255,0.06); padding-top: 16px;">
                        <label style="display: flex; align-items: center; gap: 10px; margin-bottom: 12px; cursor: pointer;">
                            <input type="checkbox" name="allow_register" value="1" <?= !empty($settings['allow_register']) ? 'checked' : '' ?>>
                            <span><strong>Mở cổng đăng ký tài khoản tự do:</strong> Cho phép thành viên tự đăng ký trên website</span>
                        </label>

                        <label style="display: flex; align-items: center; gap: 10px; margin-bottom: 12px; cursor: pointer;">
                            <input type="checkbox" name="require_key" value="1" <?= !empty($settings['require_key']) ? 'checked' : '' ?>>
                            <span><strong>Bắt buộc có License Key khi đăng ký:</strong> Chỉ người có mã Key bạn cấp mới đăng ký được</span>
                        </label>

                        <label style="display: flex; align-items: center; gap: 10px; margin-bottom: 12px; cursor: pointer;">
                            <input type="checkbox" name="bind_hwid" value="1" <?= (!array_key_exists('bind_hwid', $settings) || !empty($settings['bind_hwid'])) ? 'checked' : '' ?>>
                            <span><strong>Khóa 1 tài khoản = 1 thiết bị (HWID):</strong> Tự động gắn cứng HWID ở lần đăng nhập đầu tiên cho mọi tài khoản Server Key (Chống share tài khoản)</span>
                        </label>

                        <label style="display: flex; align-items: center; gap: 10px; margin-bottom: 12px; cursor: pointer;">
                            <input type="checkbox" name="lock_master_hwid" value="1" <?= !empty($settings['lock_master_hwid']) ? 'checked' : '' ?>>
                            <span><strong>Khóa cứng HWID cho tài khoản Master Admin gốc:</strong> Mặc định Master Admin luôn chỉ cho phép 1 phiên đăng nhập đồng thời; bật mục này để khóa cứng luôn vào 1 máy cố định</span>
                        </label>
                    </div>

                    <button type="submit" class="btn btn-primary"><i class="fa-solid fa-save"></i> Lưu Cài Đặt</button>
                </form>
                <?php $masterInfo = readJsonFile(MASTER_SESSION_FILE, []); if (!empty($masterInfo['hwid'])): ?>
                <div style="margin-top: 16px; padding-top: 14px; border-top: 1px solid rgba(255,255,255,0.06); display:flex; align-items:center; justify-content:space-between; flex-wrap:wrap; gap:10px;">
                    <div style="font-size: 12.5px; color: #cbd5e1;">
                        <strong>Thiết bị Master Admin gần nhất:</strong>
                        <span class="code-box"><?= htmlspecialchars((string)$masterInfo['hwid']) ?></span>
                        <span style="color:var(--text-muted); margin-left:6px;"><?= htmlspecialchars((string)($masterInfo['device_label'] ?? '')) ?> • <?= htmlspecialchars((string)($masterInfo['last_login'] ?? '')) ?></span>
                    </div>
                    <form method="POST" style="display:inline;" onsubmit="return confirm('Xóa liên kết HWID của Master Admin gốc?');">
                        <?= csrfField() ?>
                        <input type="hidden" name="action" value="reset_master_hwid">
                        <button type="submit" class="btn btn-sm" style="background: rgba(6,182,212,0.15); color: #22d3ee;"><i class="fa-solid fa-arrows-rotate"></i> Reset HWID Master</button>
                    </form>
                </div>
                <?php endif; ?>
            </div>
        </div>

        <!-- TAB 4: LOGS -->
        <div id="logsTab" class="tab-pane" style="display: none;">
            <div class="content-card">
                <div class="card-header">
                    <span class="card-title"><i class="fa-solid fa-history"></i> Nhật Ký Hoạt Động Gần Đây</span>
                </div>
                <div class="table-responsive">
                    <table>
                        <thead>
                            <tr>
                                <th>THỜI GIAN</th>
                                <th>LOẠI</th>
                                <th>TÀI KHOẢN</th>
                                <th>NỘI DUNG</th>
                                <th>IP TRUY CẬP</th>
                            </tr>
                        </thead>
                        <tbody>
                            <?php if (empty($allLogs)): ?>
                                <tr><td colspan="5" style="text-align: center; color: var(--text-muted); padding: 30px;">Chưa có nhật ký nào.</td></tr>
                            <?php else: foreach (array_slice(array_reverse($allLogs), 0, 80) as $l):
                                $logType = (string)($l['type'] ?? ($l['action'] ?? 'event'));
                                $logUser = (string)($l['username'] ?? ($l['key'] ?? ''));
                                $logMsg = (string)($l['message'] ?? ($l['details'] ?? ''));
                            ?>
                                <tr>
                                    <td style="font-size: 11.5px; color: var(--text-muted);"><?= htmlspecialchars((string)($l['time'] ?? '')) ?></td>
                                    <td>
                                        <?php if ($logType === 'login_success' || $logType === 'KEY_ACTIVATED' || str_starts_with($logType, 'EXTEND_')): ?>
                                            <span class="badge badge-active"><?= htmlspecialchars($logType) ?></span>
                                        <?php elseif (str_contains($logType, 'FAIL') || str_contains($logType, 'DENY') || str_contains($logType, 'TAMPER') || str_contains($logType, 'REPLAY')): ?>
                                            <span class="badge badge-blocked"><?= htmlspecialchars($logType) ?></span>
                                        <?php else: ?>
                                            <span class="badge badge-member"><?= htmlspecialchars($logType) ?></span>
                                        <?php endif; ?>
                                    </td>
                                    <td><strong><?= htmlspecialchars($logUser) ?></strong></td>
                                    <td><?= htmlspecialchars($logMsg) ?></td>
                                    <td><span class="code-box"><?= htmlspecialchars((string)($l['ip'] ?? 'Unknown')) ?></span></td>
                                </tr>
                            <?php endforeach; endif; ?>
                        </tbody>
                    </table>
                </div>
            </div>
        </div>
    </div>

    <script>
        function filterKeys() {
            var query = (document.getElementById('searchKeyInput')?.value || '').trim().toLowerCase();
            var statusFilter = document.getElementById('filterKeyStatus')?.value || 'all';
            var roleFilter = document.getElementById('filterKeyRole')?.value || 'all';
            var durationFilter = document.getElementById('filterKeyDuration')?.value || 'all';
            var clearBtn = document.getElementById('clearSearchKeyBtn');

            if (clearBtn) {
                clearBtn.style.display = query ? 'block' : 'none';
            }

            var rows = document.querySelectorAll('#keysTableBody tr.key-row');
            var visibleCount = 0;

            rows.forEach(function(row) {
                var key = row.getAttribute('data-key') || '';
                var hwids = row.getAttribute('data-hwids') || '';
                var duration = row.getAttribute('data-duration') || '';
                var role = row.getAttribute('data-role') || '';
                var status = row.getAttribute('data-status') || '';
                var life = row.getAttribute('data-life') || '';
                var textContent = row.textContent.toLowerCase();

                var matchesQuery = !query || key.includes(query) || hwids.includes(query) || textContent.includes(query);
                var matchesStatus = (statusFilter === 'all')
                    || ((statusFilter === 'running' || statusFilter === 'expired' || statusFilter === 'revoked')
                        ? (life === statusFilter)
                        : (status === statusFilter));
                var matchesRole = (roleFilter === 'all') || (role === roleFilter);

                var matchesDuration = true;
                if (durationFilter !== 'all') {
                    if (durationFilter === 'permanent') {
                        matchesDuration = duration.includes('permanent') || duration.includes('vĩnh viễn') || key.includes('life');
                    } else if (durationFilter === '30d') {
                        matchesDuration = duration.includes('30') || key.includes('30d');
                    } else if (durationFilter === '7d') {
                        matchesDuration = duration.includes('7') || key.includes('7d');
                    } else if (durationFilter === '1d') {
                        matchesDuration = duration.includes('1d') || duration === '1' || key.includes('1d');
                    } else if (durationFilter === '1h') {
                        matchesDuration = duration.includes('1h') || key.includes('1h');
                    }
                }

                if (matchesQuery && matchesStatus && matchesRole && matchesDuration) {
                    row.style.display = '';
                    visibleCount++;
                } else {
                    row.style.display = 'none';
                }
            });

            var badge = document.getElementById('keyCountBadge');
            if (badge) {
                badge.textContent = visibleCount + ' / ' + rows.length + ' key';
            }

            var noMatchRow = document.getElementById('noKeyMatchRow');
            if (noMatchRow) {
                noMatchRow.style.display = (visibleCount === 0 && rows.length > 0) ? '' : 'none';
            }
        }

        function clearKeySearch() {
            var input = document.getElementById('searchKeyInput');
            if (input) {
                input.value = '';
                filterKeys();
                input.focus();
            }
        }

        function copyAllCreatedKeys() {
            var textarea = document.getElementById('allCreatedKeysTextarea');
            var btn = document.getElementById('copyAllKeysBtn');
            if (!textarea) return;

            textarea.select();
            if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(textarea.value).then(function() {
                    showCopiedFeedback(btn);
                }).catch(function() {
                    document.execCommand('copy');
                    showCopiedFeedback(btn);
                });
            } else {
                document.execCommand('copy');
                showCopiedFeedback(btn);
            }
        }

        function showCopiedFeedback(btn) {
            if (!btn) return;
            var origHtml = btn.innerHTML;
            btn.innerHTML = '<i class="fa-solid fa-check" style="color: #34d399;"></i> ĐÃ SAO CHÉP TẤT CẢ KEY!';
            btn.style.background = '#059669';
            setTimeout(function() {
                btn.innerHTML = origHtml;
                btn.style.background = 'linear-gradient(135deg, #9333ea, #06b6d4)';
            }, 2500);
        }

        function resetKeyFilters() {
            var searchInput = document.getElementById('searchKeyInput');
            var statusSelect = document.getElementById('filterKeyStatus');
            var roleSelect = document.getElementById('filterKeyRole');
            var durationSelect = document.getElementById('filterKeyDuration');
            if (searchInput) searchInput.value = '';
            if (statusSelect) statusSelect.value = 'all';
            if (roleSelect) roleSelect.value = 'all';
            if (durationSelect) durationSelect.value = 'all';
            filterKeys();
        }

        function setQuickHours(inputId, hrs) {
            var el = document.getElementById(inputId);
            if (el) {
                el.value = hrs;
                el.focus();
            }
        }

        function confirmBulkExtend(form, activeCount) {
            var hoursInput = form.querySelector('input[name="add_hours"]');
            var includeUnused = form.querySelector('input[name="include_unused"]')?.checked;
            var hrs = hoursInput ? hoursInput.value : '1';
            var msg = 'Cộng thêm +' + hrs + ' giờ cho toàn bộ ' + activeCount + ' Key đang hoạt động?';
            if (includeUnused) {
                msg += '\n(Bao gồm cả cộng giờ dự phòng cho key chưa kích hoạt)';
            }
            return confirm(msg);
        }

        function promptBanReason(form, hwid) {
            var reason = prompt('BAN vĩnh viễn thiết bị HWID:\\n' + hwid + '\\n\\nNhập lý do khóa (để trống sẽ dùng mặc định):', 'Vi phạm điều khoản sử dụng');
            if (reason === null) {
                return false;
            }
            var input = form.querySelector('input[name="reason"]');
            if (input) {
                input.value = reason.trim();
            }
            return true;
        }

        function switchPresetCategory(catKey, btn) {
            document.querySelectorAll('.preset-cat-pane').forEach(function(el) {
                el.style.display = 'none';
            });
            document.querySelectorAll('.preset-cat-btn').forEach(function(el) {
                el.classList.remove('active');
                el.style.background = 'rgba(255,255,255,0.06)';
                el.style.color = '#cbd5e1';
            });
            var target = document.getElementById('presetPane_' + catKey);
            if (target) target.style.display = 'block';
            if (btn) {
                btn.classList.add('active');
                btn.style.background = 'var(--primary)';
                btn.style.color = '#fff';
            }
            try {
                localStorage.setItem('admin_preset_cat', catKey);
            } catch (e) {}
            applyPresetFeatureFilter();
        }

        var activePresetFeature = 'all';
        function switchPresetFeature(feat, btn) {
            activePresetFeature = feat;
            document.querySelectorAll('.preset-feat-btn').forEach(function(el) {
                el.classList.remove('active');
                el.style.background = 'rgba(255,255,255,0.06)';
                el.style.color = '#cbd5e1';
                el.style.border = 'none';
            });
            if (btn) {
                btn.classList.add('active');
                btn.style.background = 'rgba(147,51,234,0.35)';
                btn.style.color = '#fff';
                btn.style.border = '1px solid rgba(168,85,247,0.5)';
            }
            applyPresetFeatureFilter();
        }

        function applyPresetFeatureFilter() {
            document.querySelectorAll('.preset-item-row').forEach(function(row) {
                var f = row.getAttribute('data-feat') || 'aim';
                row.style.display = (activePresetFeature === 'all' || f === activePresetFeature) ? '' : 'none';
            });
        }

        function bulkSetActivePresetCategory(targetStatus) {
            var activeBtn = document.querySelector('.preset-cat-btn.active');
            var catKey = activeBtn ? activeBtn.getAttribute('data-preset-cat') : 'ffvn';
            var pane = document.getElementById('presetPane_' + catKey);
            if (!pane) return;
            pane.querySelectorAll('select.preset-status-select').forEach(function(sel) {
                sel.value = targetStatus;
            });
        }

        function toggleBundledRemoved(fileName, confirmRemove) {
            if (confirmRemove && !confirm('Xóa file cũ "' + fileName + '" khỏi danh sách trên app iOS? (App sẽ tự gỡ bỏ khi đồng bộ, có thể khôi phục lại bất cứ lúc nào)')) {
                return;
            }
            var input = document.getElementById('bundledRemoveFileNameInput');
            var form = document.getElementById('bundledRemoveToggleForm');
            if (input && form) {
                input.value = fileName;
                form.submit();
            }
        }

        function submitBulkBundled(mode, onlyActiveCategory) {
            var catKey = '';
            if (onlyActiveCategory) {
                var activeBtn = document.querySelector('.preset-cat-btn.active');
                catKey = activeBtn ? (activeBtn.getAttribute('data-preset-cat') || 'ffvn') : 'ffvn';
            }
            var actionText = mode === 'remove'
                ? (onlyActiveCategory ? 'Xóa toàn bộ file cũ trong mục đang xem khỏi app iOS?' : 'Xóa TẤT CẢ file cũ tích hợp sẵn khỏi app iOS?')
                : (onlyActiveCategory ? 'Khôi phục toàn bộ file cũ trong mục đang xem về lại app iOS?' : 'Khôi phục TẤT CẢ file cũ về lại app iOS?');
            if (!confirm(actionText)) return;
            var modeInput = document.getElementById('bundledBulkModeInput');
            var catInput = document.getElementById('bundledBulkCatInput');
            var form = document.getElementById('bundledBulkForm');
            if (modeInput && catInput && form) {
                modeInput.value = mode;
                catInput.value = catKey;
                form.submit();
            }
        }

        function switchTab(tabId, btn) {
            document.querySelectorAll('.tab-pane').forEach(el => el.style.display = 'none');
            document.querySelectorAll('.tab-btn').forEach(el => el.classList.remove('active'));
            var target = document.getElementById(tabId);
            if (target) target.style.display = 'block';
            if (btn) btn.classList.add('active');
            try {
                localStorage.setItem('admin_active_tab', tabId);
            } catch (e) {}
        }

        document.addEventListener('DOMContentLoaded', function() {
            // Chống F5 nạp lại dữ liệu form POST của trình duyệt
            if (window.history.replaceState) {
                window.history.replaceState(null, null, window.location.href);
            }

            var params = new URLSearchParams(window.location.search);
            var urlTab = params.get('tab');
            var savedTab = urlTab || localStorage.getItem('admin_active_tab') || 'keysTab';
            var tabBtn = document.querySelector('.tab-btn[onclick*="' + savedTab + '"]');
            if (tabBtn) {
                switchTab(savedTab, tabBtn);
            }

            var savedPresetCat = 'ffvn';
            try {
                savedPresetCat = localStorage.getItem('admin_preset_cat') || 'ffvn';
            } catch (e) {}
            var presetBtn = document.querySelector('.preset-cat-btn[data-preset-cat="' + savedPresetCat + '"]');
            if (presetBtn) {
                switchPresetCategory(savedPresetCat, presetBtn);
            }

            // Kích hoạt bộ lọc tìm kiếm key nếu có sẵn query
            if (document.getElementById('searchKeyInput')?.value) {
                filterKeys();
            }
        });
    </script>
<?php endif; ?>

</body>
</html>
