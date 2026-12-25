#pragma once
// A JSON value as the Lua value that util.JSONToTable makes of its text. That function takes 8 to 14 ms for the description
// of a character or of a carrier, on the game's thread; making the table here takes a fraction of it, and the text need not be
// written first. It also turns some strings into something else: keys that read as numbers, "[1 2 3]" and "{1 2 3}". Plain
// whole numbers as keys are done here in the same way; whatever else it might change is refused, and the caller then
// gives the text.
#include <algorithm>
#include <cctype>
#include <string>
#include <string_view>
namespace mmd::lua_json {
constexpr int MostDepth=12; // two places on Lua's stack for each level
// The key as a whole number written as Lua would write it ("0", "15"), or -1.
inline double wholeNumber(std::string_view key){
 if(key.empty()||key.size()>15||(key.size()>1&&key.front()=='0')||!std::all_of(key.begin(),key.end(),[](char c){return c>='0'&&c<='9';}))return -1;
 double n=0;for(char c:key)n=n*10+(c-'0');return n;
}
// Whether a text could be read as a number of any notation: a digit in it, and only what numbers are written with.
inline bool numberLike(std::string_view text){
 bool digit=false;for(char c:text){digit|=c>='0'&&c<='9';if(!std::isxdigit(static_cast<unsigned char>(c))&&std::string_view("+-.xXpP \t\r\n").find(c)==std::string_view::npos)return false;}
 return digit;
}
inline bool plainText(std::string_view text){
 if(text.find('\0')!=std::string_view::npos)return false;
 if(text.empty()||(text.front()!='['&&text.front()!='{'))return true;
 // A vector or an angle begins with a number behind the bracket.
 text.remove_prefix(1);while(!text.empty()&&std::isspace(static_cast<unsigned char>(text.front())))text.remove_prefix(1);
 return !text.empty()&&std::string_view("0123456789+-.").find(text.front())==std::string_view::npos&&!text.starts_with("nan")&&!text.starts_with("inf");
}
template<class Json> bool certain(const Json& v,int depth=0){
 if(depth>=MostDepth||v.is_null()||v.is_binary()||v.is_discarded())return false;
 if(v.is_string())return plainText(v.template get_ref<const std::string&>());
 if(v.is_array())return std::all_of(v.begin(),v.end(),[&](const Json& x){return certain(x,depth+1);});
 if(v.is_object())for(auto it=v.begin();it!=v.end();++it){
  const std::string& key=it.key();
  if(key.find('\0')!=std::string::npos||(wholeNumber(key)<0&&(key.empty()||numberLike(key)))||!certain(it.value(),depth+1))return false;
 }
 return true;
}
// Onto the stack. Only for what is certain().
template<class Lua,class Json> void push(Lua* l,const Json& v){
 if(v.is_string()){const auto& s=v.template get_ref<const std::string&>();l->PushString(s.c_str(),unsigned(s.size()));}
 else if(v.is_boolean())l->PushBool(v.template get<bool>());
 else if(v.is_number())l->PushNumber(v.template get<double>());
 else{
  l->CreateTable();
  if(v.is_array()){double i=0;for(auto& x:v){l->PushNumber(++i);push(l,x);l->RawSet(-3);}}
  else for(auto it=v.begin();it!=v.end();++it){const auto n=wholeNumber(it.key());if(n>=0)l->PushNumber(n);else l->PushString(it.key().c_str(),unsigned(it.key().size()));push(l,it.value());l->RawSet(-3);}
 }
}
}
