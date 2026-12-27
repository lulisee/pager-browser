import Foundation
import WebKit

/// 所有注入页面的脚本集中在此，使用 raw multiline string 避免转义出错
enum JSAssets {

    /// Bing 桌面版移动化排版：隐藏侧栏/广告，把结果列表收窄为单列
    static let bingMobileCSS = #"""
    (function(){
      var css = [
        '#b_header{padding:6px 10px !important;min-height:0 !important;background:#fff !important;}',
        '#b_header .b_logo{transform:scale(.82);transform-origin:left center;}',
        '#b_sidebar,#b_context,#b_rich,#b_ans,#billboard,#b_pole,.b_ad,.b_adTop,.b_adBottom,.b_adsPIContainer,.b_adBorder,.sb_tbhlp,.b_moreLink,#b_footer,.b_widePag,.sb_pag{display:none !important;}',
        '#b_content,#b_results{width:100% !important;max-width:100% !important;margin:0 !important;padding:0 12px 24px 12px !important;box-sizing:border-box !important;}',
        '#b_results>li.b_algo{padding:14px 0 !important;margin:0 !important;border-bottom:1px solid #eceff3 !important;}',
        '#b_results .b_algo h2{font-size:18px !important;line-height:1.32 !important;margin:0 0 6px 0 !important;}',
        '#b_results .b_algo .b_caption p{font-size:15px !important;line-height:1.5 !important;margin:0 !important;}',
        '#b_results .b_algo .b_attribution{font-size:12px !important;margin-top:6px !important;}',
        '#sb_form{width:100% !important;max-width:100% !important;}',
        'body{font-size:15px !important;-webkit-text-size-adjust:100% !important;overflow-x:hidden !important;}',
        '.b_hide{display:none !important;}'
      ].join('\n');
      var s = document.getElementById('pager-mobile-css');
      if(!s){ s = document.createElement('style'); s.id='pager-mobile-css'; document.head.appendChild(s); }
      s.textContent = css;
    })();
    """#

    /// 仅在 csdn.net 注入：定时清理登录弹窗与遮罩，恢复页面滚动
    static let csdnBlockJS = #"""
    (function(){
      if(window.__pagerCsdnTimer) return;
      var SEL = [
        '.login-modal','#login-modal','.modal-login','.login-dialog','.login_box',
        '[class*="login-modal"]','[class*="login-dialog"]','[class*="login_pop"]',
        '[id*="loginModal"]','[id*="loginBox"]','.passport-login','.csdn-login',
        '.login-mask','.modal-mask','.mask-login'
      ].join(',');
      function kill(){
        try{
          var nodes = document.querySelectorAll(SEL);
          for(var i=0;i<nodes.length;i++){
            var e = nodes[i];
            if(!e || !e.parentNode) continue;
            var cls = String(e.className||'') + ' ' + String(e.id||'');
            if(/login|passport|modal|mask/i.test(cls)){
              e.style.setProperty('display','none','important');
              e.style.setProperty('visibility','hidden','important');
            }
          }
          document.body.style.overflow = '';
          document.documentElement.style.overflow = '';
        }catch(err){}
      }
      window.__pagerCsdnTimer = setInterval(kill, 500);
      document.addEventListener('DOMContentLoaded', kill);
      kill();
    })();
    """#

    /// 点选屏蔽注入的 CSS
    static func elementBlockCSS(_ rules: [String]) -> String {
        guard !rules.isEmpty else { return "" }
        let escaped = rules.map {
            $0.replacingOccurrences(of: "\\", with: "\\\\")
              .replacingOccurrences(of: "'", with: "\\'")
        }
        let joined = escaped.joined(separator: ",")
        return #"""
        (function(){
          var css = '@@RULES@@{display:none !important;}';
          var s = document.getElementById('pager-block-css');
          if(!s){ s = document.createElement('style'); s.id='pager-block-css'; document.head.appendChild(s); }
          s.textContent = css;
        })();
        """#.replacingOccurrences(of: "@@RULES@@", with: joined)
    }

    /// 点选广告/元素模式
    static let pickerJS = #"""
    (function(){
      if(window.__pagerPicker){ window.__pagerPicker.off(); return; }
      var hl = null;
      function esc(s){ return String(s).replace(/([^a-zA-Z0-9_-])/g,'\\$1'); }
      function selectorOf(el){
        if(!el || el === document.body || el === document.documentElement) return '';
        if(el.id) return '#' + esc(el.id);
        var parts = [];
        var cur = el;
        while(cur && cur !== document.body && cur !== document.documentElement && parts.length < 5){
          var tag = cur.tagName.toLowerCase();
          var idx = 1, sib = cur.previousElementSibling;
          while(sib){ if(sib.tagName === cur.tagName) idx++; sib = sib.previousElementSibling; }
          var part = tag;
          if(cur.className && typeof cur.className === 'string'){
            var c = cur.className.trim().split(/\s+/).filter(Boolean).slice(0,2).map(esc).join('.');
            if(c) part += '.' + c;
          }
          if(idx > 1 || part.indexOf('.') < 0) part += ':nth-of-type(' + idx + ')';
          parts.unshift(part);
          cur = cur.parentElement;
        }
        return parts.join(' > ');
      }
      function onMove(e){
        var t = e.target;
        if(!t || t.id === 'pager-picker-bar') return;
        if(hl) hl.style.outline = '';
        hl = t;
        hl.style.outline = '3px solid #ff4d4f';
        hl.style.outlineOffset = '-2px';
      }
      function onPick(e){
        var t = e.target;
        if(!t || t.id === 'pager-picker-bar') return;
        e.preventDefault(); e.stopPropagation();
        var sel = selectorOf(t);
        if(sel && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerPicker){
          window.webkit.messageHandlers.pagerPicker.postMessage({
            selector: sel,
            text: String(t.innerText || t.tagName).slice(0,80),
            host: location.host
          });
        }
        off();
      }
      function off(){
        document.removeEventListener('touchmove', onMove, true);
        document.removeEventListener('mousemove', onMove, true);
        document.removeEventListener('touchend', onPick, true);
        document.removeEventListener('click', onPick, true);
        if(hl) hl.style.outline = '';
        hl = null;
        var bar = document.getElementById('pager-picker-bar');
        if(bar) bar.remove();
        window.__pagerPicker = null;
      }
      var bar = document.createElement('div');
      bar.id = 'pager-picker-bar';
      bar.textContent = '点选要屏蔽的元素 · 点击顶部提示条取消';
      bar.style.cssText = 'position:fixed;top:0;left:0;right:0;z-index:2147483647;background:#1358AC;color:#fff;font:14px/1.4 -apple-system,sans-serif;text-align:center;padding:10px 12px;';
      bar.addEventListener('click', off);
      document.documentElement.appendChild(bar);
      document.addEventListener('touchmove', onMove, true);
      document.addEventListener('mousemove', onMove, true);
      document.addEventListener('touchend', onPick, true);
      document.addEventListener('click', onPick, true);
      window.__pagerPicker = { off: off };
    })();
    """#

    /// GM API 兼容层 + 全局错误日志
    static func bridgeJS(gmValues: [String: String]) -> String {
        let json = (try? JSONSerialization.data(withJSONObject: gmValues)) ?? Data("{}".utf8)
        let jsonStr = String(data: json, encoding: .utf8) ?? "{}"
        let escaped = jsonStr.replacingOccurrences(of: "'", with: "\\'")
        return #"""
        (function(){
          function post(obj){
            if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
              try{ window.webkit.messageHandlers.pagerBridge.postMessage(obj); }catch(e){}
            }
          }
          window.__gmValues = JSON.parse('@@GM@@');
          window.__gmCallbacks = {};
          window.GM_getValue = function(k, def){
            return Object.prototype.hasOwnProperty.call(window.__gmValues, k) ? window.__gmValues[k] : def;
          };
          window.GM_setValue = function(k, v){
            window.__gmValues[k] = String(v);
            post({action:'gmSet', key:k, value:String(v)});
          };
          window.GM_deleteValue = function(k){
            delete window.__gmValues[k];
            post({action:'gmDelete', key:k});
          };
          window.GM_xmlhttpRequest = function(detail){
            var id = 'gm_' + Date.now() + '_' + Math.floor(Math.random()*100000);
            if(detail && typeof detail.onload === 'function') window.__gmCallbacks[id] = detail.onload;
            post({action:'gmXHR', id:id, method:detail.method||'GET', url:detail.url,
                  headers:detail.headers||{}, data:detail.data||null, responseType:detail.responseType||'text'});
            return {abort:function(){ post({action:'gmAbort', id:id}); }};
          };
          window.addEventListener('error', function(e){
            post({action:'log', source:'Page', message:String(e.message||'') + ' @ ' + String(e.filename||'').slice(-60) + ':' + String(e.lineno||'')});
          });
          window.addEventListener('unhandledrejection', function(e){
            post({action:'log', source:'Promise', message:String(e.reason||'unhandled rejection')});
          });
        })();
        """#.replacingOccurrences(of: "@@GM@@", with: escaped)
    }

    /// 扫描当前页面 localStorage / sessionStorage / document.cookie 中的 token
    static let tokenScanJS = #"""
    (function(){
      var out = [];
      var rx = /(token|auth|jwt|session|access|refresh|bearer|secret|key)/i;
      function add(src, k, v){
        if(rx.test(k) && typeof v === 'string' && v.length > 0 && v.length < 1200){
          out.push({source:src, key:k, value:v});
        }
      }
      try{
        for(var i=0;i<localStorage.length;i++){ var k=localStorage.key(i); add('localStorage',k,localStorage.getItem(k)); }
        for(var j=0;j<sessionStorage.length;j++){ var k2=sessionStorage.key(j); add('sessionStorage',k2,sessionStorage.getItem(k2)); }
        document.cookie.split(';').forEach(function(c){
          var p = c.indexOf('='); if(p>0) add('cookie', c.slice(0,p).trim(), c.slice(p+1).trim());
        });
      }catch(e){}
      if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
        window.webkit.messageHandlers.pagerBridge.postMessage({action:'tokens', items:out});
      }
    })();
    """#

    /// 嗅探 <a download> 与 blob 下载链接
    static let downloadHookJS = #"""
    (function(){
      if(window.__pagerDownloadHook) return;
      window.__pagerDownloadHook = true;
      document.addEventListener('click', function(e){
        try{
          var a = e.target;
          while(a && a.tagName !== 'A') a = a.parentElement;
          if(!a) return;
          var href = a.getAttribute('href') || '';
          var dl = a.hasAttribute('download');
          if(!dl && href.indexOf('blob:') !== 0 && href.indexOf('data:') !== 0) return;
          var name = a.getAttribute('download') || (a.innerText || '').trim().slice(0,60) || 'download';
          if(href.indexOf('blob:') === 0){
            e.preventDefault();
            fetch(href).then(function(r){ return r.blob(); }).then(function(b){
              if(b.size > 20 * 1024 * 1024) return;
              var fr = new FileReader();
              fr.onload = function(){
                if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
                  window.webkit.messageHandlers.pagerBridge.postMessage({
                    action:'blobDownload', name:name, mime:b.type, base64:String(fr.result||'').split(',')[1] || ''
                  });
                }
              };
              fr.readAsDataURL(b);
            }).catch(function(){});
          } else if (dl && window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge) {
            window.webkit.messageHandlers.pagerBridge.postMessage({action:'linkDownload', name:name, url:href});
          }
        }catch(err){}
      }, true);
    })();
    """#

    /// 读取 Bing 桌面版「下一页 / 上一页」链接
    static let bingPaginationJS = #"""
    (function(){
      function href(sel){
        var a = document.querySelector(sel);
        return a ? a.href : '';
      }
      var next = href('a.sb_pagN') || href('.b_widePag[title*="下一页"]') || '';
      var prev = href('a.sb_pagP') || '';
      if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
        window.webkit.messageHandlers.pagerBridge.postMessage({action:'pagination', next:next, prev:prev});
      }
    })();
    """#

    /// 按 @run-at 包装用户脚本
    static func wrapUserScript(_ script: UserScript) -> (source: String, injectionTime: WKUserScriptInjectionTime) {
        let body = script.source
        let time: WKUserScriptInjectionTime = script.runAt == "document-start" ? .atDocumentStart : .atDocumentEnd
        let wrapped: String
        if script.runAt == "document-idle" {
            wrapped = #"""
            (function(){
              function run(){ try{ @@BODY@@ }catch(e){
                if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
                  window.webkit.messageHandlers.pagerBridge.postMessage({action:'log',source:'@@NAME@@',message:String(e)});
                }
              }}
              if(document.readyState === 'complete') setTimeout(run, 60);
              else window.addEventListener('load', function(){ setTimeout(run, 60); }, {once:true});
            })();
            """#.replacingOccurrences(of: "@@BODY@@", with: body)
                .replacingOccurrences(of: "@@NAME@@", with: script.name.replacingOccurrences(of: "'", with: ""))
        } else {
            wrapped = #"""
            (function(){ try{ @@BODY@@ }catch(e){
              if(window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.pagerBridge){
                window.webkit.messageHandlers.pagerBridge.postMessage({action:'log',source:'@@NAME@@',message:String(e)});
              }
            }})();
            """#.replacingOccurrences(of: "@@BODY@@", with: body)
                .replacingOccurrences(of: "@@NAME@@", with: script.name.replacingOccurrences(of: "'", with: ""))
        }
        return (wrapped, time)
    }
}
